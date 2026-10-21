import Foundation
import SwiftData

/// Settings and equipment-profile writes. Every write touches the row and saves.
@MainActor
struct SettingsStore {
    let context: ModelContext
    let userId: UUID
    var clock: () -> Date = { .now }

    func settings() throws -> UserSettings {
        try UserSettings.current(userId: userId, in: context)
    }

    func update(_ edit: (UserSettings) -> Void) throws {
        let s = try settings()
        edit(s)
        s.touch(at: clock())
        try context.save()
    }

    /// Settings › Workout "Cable step" and "Machine step": the stack step in kg, clamped to `stackIncrementRange`. Landing on
    /// the engine's own default stores nil, which shows as "Default" and is how a step goes back to it.
    func setCableIncrementKg(_ kg: Double) throws {
        try update { $0.cableIncrementKg = Self.storedStackIncrement(kg) }
    }

    func setMachineIncrementKg(_ kg: Double) throws {
        try update { $0.machineIncrementKg = Self.storedStackIncrement(kg) }
    }

    static func storedStackIncrement(_ kg: Double) -> Double? {
        let range = UserSettings.stackIncrementRange
        let step = (min(max(kg, range.lowerBound), range.upperBound) * 2).rounded() / 2
        return step == UserSettings.defaultStackIncrementKg ? nil : step
    }

    /// M9: protein target in g/kg body weight, clamped to 1.2–2.2 in 0.1 steps (spec §7.5).
    func setProteinGPerKg(_ value: Double) throws {
        try update { $0.proteinGPerKg = ProteinMath.clampGPerKg(value) }
    }

    /// "Log effort (RIR)": merged into the synced preferences so Claude sees it too.
    func setTracksRIR(_ on: Bool) throws {
        try updatePreferences { $0["track_rir"] = .bool(on) }
    }

    /// Settings › Strava "Upload workouts automatically": synced so the server knows before it uploads.
    func setStravaAutoUpload(_ on: Bool) throws {
        try updatePreferences { $0[UserSettings.stravaAutoUploadKey] = .bool(on) }
    }

    /// Settings › Strava, a kind's visibility: sets `preferences.strava_visibility.<kind>`, keeping the other kinds and any
    /// keys this build doesn't know (a kind a newer build added). The caller then syncs.
    func setStravaVisibility(_ visibility: StravaVisibility, for kind: StravaKind) throws {
        try updatePreferences { prefs in
            var chosen: [String: JSONValue] = [:]
            if case .object(let current)? = prefs[UserSettings.stravaVisibilityKey] { chosen = current }
            chosen[kind.rawValue] = .string(visibility.rawValue)
            prefs[UserSettings.stravaVisibilityKey] = .object(chosen)
        }
    }

    /// Settings › Workout "Hold countdown" (seconds, clamped; 0: off): synced with the other preferences.
    func setHoldCountdownS(_ seconds: Int) throws {
        try updatePreferences { $0[UserSettings.holdCountdownKey] = .number(Double(UserSettings.clampHoldCountdown(Double(seconds)))) }
    }

    /// Settings › Agent › Coach notes: replaces `preferences.coach_notes` (blank removes it), keeping every other key.
    /// Throws `CoachNotesError.tooLong` past the server's 3,000 characters, unless the notes are no longer than the
    /// ones the editor opened with (`openedWith`). The caller then syncs.
    func setCoachNotes(_ notes: String, openedWith original: String? = nil) throws {
        guard CoachNotes.fits(notes, openedWith: original) else { throw CoachNotesError.tooLong(length: CoachNotes.length(notes)) }
        let blank = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        try updatePreferences { $0[CoachNotes.preferenceKey] = blank ? nil : .string(notes) }
    }

    /// Edits the synced preferences object, keeping keys this build doesn't know.
    private func updatePreferences(_ edit: (inout [String: JSONValue]) -> Void) throws {
        try update { s in
            var prefs: [String: JSONValue] = [:]
            if case .object(let current)? = try? JSONDecoder().decode(JSONValue.self, from: s.preferences) { prefs = current }
            edit(&prefs)
            s.preferences = (try? JSONEncoder().encode(JSONValue.object(prefs))) ?? s.preferences
        }
    }

    /// v1.1 `today_profile`: the profile picked on Today for `date` (YYYY-MM-DD); nil clears the pick.
    func setTodayProfile(_ id: UUID?, date: String) throws {
        let s = try settings()
        let newDate = id == nil ? nil : date
        guard s.todayProfileId != id?.wireString || s.todayProfileDate != newDate else { return }
        try update {
            $0.todayProfileDate = newDate
            $0.todayProfileId = id?.wireString
        }
    }

    /// Notifications (spec §5.1): edits the synced prefs, keeping keys a newer build added. Touches the row only when
    /// something changed; the caller then syncs and reschedules (`AppModel.notificationSettingsChanged`).
    func setNotificationPrefs(_ edit: (inout NotificationPrefs) -> Void) throws {
        let s = try settings()
        let current = s.notificationPrefs
        var prefs = current
        edit(&prefs)
        guard prefs != current else { return }
        try update { $0.notifications = prefs.merged(into: $0.notifications) }
    }

    // MARK: Plates and bands

    /// Replaces the plate inventory, dropping empty rows and sorting heaviest first.
    func setPlates(_ plates: [PlateSpec]) throws {
        try update { $0.plates = plates.filter { $0.kg > 0 && $0.count > 0 }.sorted { $0.kg > $1.kg } }
    }

    /// Replaces the bands, dropping unnamed rows and sorting lightest first.
    func setBands(_ bands: [BandSpec]) throws {
        try update {
            $0.bands = bands
                .map { BandSpec(color: $0.color.trimmingCharacters(in: .whitespaces), kg: $0.kg) }
                .filter { !$0.color.isEmpty && $0.kg > 0 }
                .sorted { $0.kg < $1.kg }
        }
    }

    // MARK: Equipment profiles

    func profiles() throws -> [EquipmentProfile] {
        try context.fetch(FetchDescriptor<EquipmentProfile>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
    }

    @discardableResult
    func addProfile(name: String, equipment: [String], weekdays: [Int] = []) throws -> EquipmentProfile {
        let sort = (try profiles().map(\.sort).max() ?? -1) + 1
        let p = EquipmentProfile(name: name, equipment: equipment.sorted(), defaultWeekdays: weekdays.sorted(),
                                 sort: sort, createdAt: clock(), updatedAt: clock())
        context.insert(p)
        try context.save()
        return p
    }

    /// Updates a profile. A weekday can be the default for only one profile, so the chosen
    /// weekdays are removed from every other profile.
    func updateProfile(_ p: EquipmentProfile, name: String, equipment: [String], weekdays: [Int]) throws {
        let days = Set(weekdays)
        for other in try profiles() where other.id != p.id && !days.isDisjoint(with: other.defaultWeekdays) {
            other.defaultWeekdays = other.defaultWeekdays.filter { !days.contains($0) }
            other.touch(at: clock())
        }
        p.name = name
        p.equipment = equipment.sorted()
        p.defaultWeekdays = days.sorted()
        p.touch(at: clock())
        try context.save()
    }

    func deleteProfile(_ p: EquipmentProfile) throws {
        p.markDeleted(at: clock())
        try context.save()
    }

    /// Creates Gym, Home and Nothing when the user has no profiles.
    func addDefaultProfilesIfNone() throws {
        guard try profiles().isEmpty else { return }
        let gym = EquipmentCatalog.all.filter { $0 != "other" }
        try addProfile(name: "Gym", equipment: gym, weekdays: [1, 2, 3, 4, 5])
        try addProfile(name: "Home", equipment: ["bands", "dumbbell", "pull_up_bar"], weekdays: [6, 7])
        try addProfile(name: "Nothing", equipment: [])
    }
}
