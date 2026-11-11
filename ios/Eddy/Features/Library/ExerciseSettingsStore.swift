import Foundation
import SwiftData

/// What the exercise page's "Your settings" section edits: the athlete's own fields of one exercise's
/// `user_exercise_settings` row. The coach's switches (ignore next target, suppressed codes, their reason) are not here:
/// the app shows them and clears them, and never turns them on.
struct ExerciseSettingsDraft: Equatable, Sendable {
    var exerciseId: String
    var repsMin: Int?
    var repsMax: Int?
    var loadIncrementKg: Double?
    var preference: ExercisePreference?
    var maxTestIntervalDays: Int?
    var athleteNote: String?

    init(exerciseId: String, row: ExerciseSettings? = nil) {
        self.exerciseId = exerciseId
        repsMin = row?.repsMin
        repsMax = row?.repsMax
        loadIncrementKg = row?.loadIncrementKg
        preference = row?.preference
        maxTestIntervalDays = row?.maxTestIntervalDays
        athleteNote = row?.athleteNote
    }

    /// The note as stored: trimmed and capped, nil when empty. Trimming happens only when a note is committed.
    static func normalizedNote(_ note: String?) -> String? {
        let trimmed = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(ExerciseSettings.athleteNoteMaxLength))
    }

    /// Every field is "no rule".
    var isAllDefault: Bool {
        repsMin == nil && repsMax == nil && loadIncrementKg == nil && preference == nil && maxTestIntervalDays == nil
            && (athleteNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum ExerciseSettingsError: Error, Equatable {
    /// The row would switch something on without a reason, which the server refuses (`invalid_exercise_settings`).
    case missingReason
}

/// Writes of `ExerciseSettings`, the way `SettingsStore` writes the settings row: touch the row, save, and the caller
/// syncs. One live row per exercise. A row with no rule left is deleted (a tombstone, so the delete syncs).
@MainActor
struct ExerciseSettingsStore {
    let context: ModelContext
    var clock: () -> Date = { .now }

    /// Server bounds (`ExerciseSettingsRow` in backend/src/shared/exercise-settings.ts).
    static let repsRange = 1...100
    static let loadStepRange = 0.5...100.0

    func row(for exerciseId: String) throws -> ExerciseSettings? {
        try ExerciseSettings.forExercise(exerciseId, in: context)
    }

    /// Writes the athlete's fields onto the exercise's row (made if needed), keeping the coach's switches as they are.
    /// All-default fields and no switch left: the row is deleted, or never made. Values are clamped to what the server
    /// accepts. Throws `missingReason` (nothing written) when the row would hold a switch with no reason.
    @discardableResult
    func save(_ draft: ExerciseSettingsDraft) throws -> ExerciseSettings? {
        let existing = try row(for: draft.exerciseId)
        if let existing, !existing.hasRequiredReason { throw ExerciseSettingsError.missingReason }
        let hasSwitch = existing.map { $0.ignoreNextTarget || !$0.suppressWarnings.isEmpty } ?? false
        if draft.isAllDefault && !hasSwitch {
            if let existing {
                existing.markDeleted(at: clock())
                try context.save()
            }
            return nil
        }

        let target = existing ?? {
            let new = ExerciseSettings(exerciseId: draft.exerciseId, now: clock())
            context.insert(new)
            return new
        }()
        let repsMin = draft.repsMin.map { min(max($0, Self.repsRange.lowerBound), Self.repsRange.upperBound) }
        var repsMax = draft.repsMax.map { min(max($0, Self.repsRange.lowerBound), Self.repsRange.upperBound) }
        if let low = repsMin, let high = repsMax, low > high { repsMax = low }
        target.repsMin = repsMin
        target.repsMax = repsMax
        // A step of 0 or less is "no rule", not a zero step.
        target.loadIncrementKg = draft.loadIncrementKg.flatMap { $0 > 0 ? min(max($0, Self.loadStepRange.lowerBound), Self.loadStepRange.upperBound) : nil }
        target.preference = draft.preference
        // The reason only explains a switch; with none on a stale one would be sent for nothing.
        if !hasSwitch { target.reason = nil }
        target.maxTestIntervalDays = draft.maxTestIntervalDays.map {
            min(max($0, ExerciseSettings.maxTestIntervalRange.lowerBound), ExerciseSettings.maxTestIntervalRange.upperBound)
        }
        // The note is the athlete's own words. A change restarts the coach's acknowledgement; an empty note is no note.
        let newNote = ExerciseSettingsDraft.normalizedNote(draft.athleteNote)
        if newNote != target.athleteNote {
            target.athleteNote = newNote
            target.athleteNoteAt = newNote == nil ? nil : clock()
            target.athleteNoteAckAt = nil
        }
        target.touch(at: clock())
        try context.save()
        return target
    }

    /// "Clear" on "Ignores next target": the switch goes; the reason goes with the last switch (and a row whose
    /// remaining switch has no reason loses both).
    func clearIgnoreNextTarget(_ exerciseId: String) throws {
        try clearSwitches(exerciseId) { $0.ignoreNextTarget = false }
    }

    /// "Clear" on "Suppresses ...": every suppressed code goes; the reason goes with the last switch.
    func clearSuppressedWarnings(_ exerciseId: String) throws {
        try clearSwitches(exerciseId) { $0.suppressWarnings = [] }
    }

    private func clearSwitches(_ exerciseId: String, _ edit: (ExerciseSettings) -> Void) throws {
        guard let row = try row(for: exerciseId) else { return }
        edit(row)
        // A switch left on without a reason is a row the server refuses, and the one Clear that could fix it would
        // throw: so a clear that would leave one clears both switches (and, below, the reason).
        if !row.hasRequiredReason {
            row.ignoreNextTarget = false
            row.suppressWarnings = []
        }
        let hasSwitch = row.ignoreNextTarget || !row.suppressWarnings.isEmpty
        // The reason only explains a switch; with none left a stale one would be sent for nothing.
        if !hasSwitch { row.reason = nil }
        let ownFields = ExerciseSettingsDraft(exerciseId: exerciseId, row: row)
        if !hasSwitch && ownFields.isAllDefault {
            row.markDeleted(at: clock())
        } else {
            row.touch(at: clock())
        }
        try context.save()
    }

    // MARK: Reading

    /// Exercise id → the athlete's avoid / prefer marker, for the live rows that have one.
    static func preferences(in context: ModelContext) -> [String: ExercisePreference] {
        let rows = (try? context.fetch(FetchDescriptor<ExerciseSettings>(
            predicate: #Predicate { $0.deletedAt == nil && $0.preferenceRaw != nil }))) ?? []
        return preferences(from: rows)
    }

    static func preferences(from rows: [ExerciseSettings]) -> [String: ExercisePreference] {
        var out: [String: ExercisePreference] = [:]
        for row in rows where row.deletedAt == nil {
            if let preference = row.preference { out[row.exerciseId] = preference }
        }
        return out
    }

    /// The exercises marked "avoid": substitutes and suggestions skip them.
    static func avoidedIds(in context: ModelContext) -> Set<String> {
        Set(preferences(in: context).filter { $0.value == .avoid }.keys)
    }
}

/// One of the coach's switches on an exercise, as the page shows it (read-only, with a Clear action).
struct ExerciseSettingsSwitchLine: Equatable, Identifiable {
    enum Kind: Equatable {
        case ignoreNextTarget, suppressWarnings

        /// The Clear button's VoiceOver label: two buttons both called "Clear" can't be told apart.
        var clearLabel: String {
            switch self {
            case .ignoreNextTarget: "Clear ignore next target"
            case .suppressWarnings: "Clear suppressed warnings"
            }
        }
    }
    let kind: Kind
    let text: String
    var id: Kind { kind }

    /// "Ignores next target: <reason>" and "Suppresses <codes>: <reason>" for each switch that is on.
    static func lines(for row: ExerciseSettings?) -> [ExerciseSettingsSwitchLine] {
        guard let row, row.deletedAt == nil else { return [] }
        let reason = (row.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        func line(_ kind: Kind, _ head: String) -> ExerciseSettingsSwitchLine {
            ExerciseSettingsSwitchLine(kind: kind, text: reason.isEmpty ? head : "\(head): \(reason)")
        }
        var out: [ExerciseSettingsSwitchLine] = []
        if row.ignoreNextTarget { out.append(line(.ignoreNextTarget, "Ignores next target")) }
        if !row.suppressWarnings.isEmpty {
            out.append(line(.suppressWarnings, "Suppresses \(row.suppressWarnings.map(Self.plainWords).joined(separator: ", "))"))
        }
        return out
    }

    /// A suppressible warning code in the athlete's words; a code this build doesn't know shows as sent.
    static func plainWords(_ code: String) -> String {
        switch code {
        case "equipment_missing": "equipment warning"
        case "e1rm_stall": "e1RM stall"
        case "rir_drift": "RIR drift"
        case "no_deload_8w": "8-week deload"
        default: code
        }
    }
}
