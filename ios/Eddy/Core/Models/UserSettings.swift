import Foundation
import SwiftData

/// Table `user_settings`. One row per user; `id == user_id`.
@Model
final class UserSettings {
    #Index<UserSettings>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var units: String
    var timezone: String
    var sex: String?
    var birthYear: Int?
    var trainingStatus: String
    var preferredTrainingTime: String
    var hrRest: Double?
    var hrMax: Double?
    var proteinGPerKg: Double
    var barKg: Double
    /// kg between the user's dumbbells, per dumbbell. Dumbbell weights are logged as the total of both, so the
    /// engine's load targets step by twice this (migration 0012).
    var dumbbellIncrementKg: Double = UserSettings.defaultDumbbellIncrementKg
    /// kg between the user's cable and machine stack pins (migration 0029). nil: the engine's default step.
    var cableIncrementKg: Double?
    var machineIncrementKg: Double?
    /// `today_profile` (v1.1): the equipment profile picked on Today, or by Claude, for one local date.
    /// Both nil = no pick. `todayProfileId` keeps the wire string so an unknown id round-trips unchanged.
    var todayProfileDate: String?
    var todayProfileId: String?
    var plates: [PlateSpec]
    var bands: [BandSpec]
    var defaultRestS: Int
    /// JSON object bytes (goals, days per week, free text for Claude).
    var preferences: Data
    /// `notifications` (notifications spec §5.1): raw JSON object bytes, or empty for null (every default applies).
    /// Read and edited through `notificationPrefs` / `SettingsStore.setNotificationPrefs`, which keep unknown keys.
    var notifications: Data = Data()
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    /// Matches the server column default (backend/migrations/0012_dumbbell_increment.sql).
    static let defaultDumbbellIncrementKg: Double = 2

    /// The step a cable or machine stack takes when the setting is nil (backend/src/engine/progression.ts
    /// `DEFAULT_STACK_INCREMENT_KG`), and the range Settings steps through in half kilos.
    static let defaultStackIncrementKg: Double = 2.5
    static let stackIncrementRange: ClosedRange<Double> = 0.5...20

    /// Plates per side of the bar. Matches the server's first-sign-in row (DEFAULT_PLATES in
    /// backend/src/auth/users.ts), which wins on the first pull anyway.
    static let defaultPlates: [PlateSpec] = [
        PlateSpec(kg: 25, count: 2), PlateSpec(kg: 20, count: 1), PlateSpec(kg: 15, count: 1),
        PlateSpec(kg: 10, count: 1), PlateSpec(kg: 5, count: 1), PlateSpec(kg: 2.5, count: 1),
        PlateSpec(kg: 1.25, count: 1),
    ]
    /// Rogue Monster Band ratings, matching DEFAULT_BANDS in backend/src/auth/users.ts. Editable in Settings.
    static let defaultBands: [BandSpec] = [
        BandSpec(color: "orange", kg: 4), BandSpec(color: "red", kg: 8), BandSpec(color: "blue", kg: 14),
        BandSpec(color: "green", kg: 18), BandSpec(color: "black", kg: 29), BandSpec(color: "purple", kg: 43),
    ]

    init(id: UUID, units: UnitSystem = .metric, timezone: String = "Australia/Sydney",
         trainingStatus: String = "trained", barKg: Double = 20,
         plates: [PlateSpec] = UserSettings.defaultPlates, bands: [BandSpec] = UserSettings.defaultBands,
         defaultRestS: Int = 120, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = false) {
        self.id = id; self.units = units.rawValue; self.timezone = timezone; self.sex = nil
        self.birthYear = nil; self.trainingStatus = trainingStatus; self.preferredTrainingTime = "07:00"
        self.hrRest = nil; self.hrMax = nil; self.proteinGPerKg = 1.6; self.barKg = barKg
        self.plates = plates; self.bands = bands; self.defaultRestS = defaultRestS
        self.preferences = Data("{}".utf8); self.createdAt = createdAt; self.updatedAt = updatedAt
        self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    var unitSystem: UnitSystem { UnitSystem(rawValue: units) ?? .metric }

    /// "Log effort (RIR)" in Settings: `preferences.track_rir`, off unless set. Off hides RIR targets and the RIR
    /// picker; sets are logged without RIR and the engine assumes 2.
    var tracksRIR: Bool {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: preferences),
              case .bool(let on)? = prefs["track_rir"] else { return false }
        return on
    }

    /// Settings › Strava "Upload workouts automatically": `preferences.strava_auto_upload`, on unless set to false.
    /// The server reads the same key before it uploads a finished workout.
    var stravaAutoUpload: Bool {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: preferences),
              case .bool(let on)? = prefs[Self.stravaAutoUploadKey] else { return true }
        return on
    }

    static let stravaAutoUploadKey = "strava_auto_upload"

    /// Settings › Strava visibility of `kind`: `preferences.strava_visibility[kind]`, shown in the feed unless set.
    /// The server reads the same key before it uploads (or skips, or hides) an activity.
    func stravaVisibility(_ kind: StravaKind) -> StravaVisibility {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: preferences),
              case .object(let map)? = prefs[Self.stravaVisibilityKey],
              case .string(let raw)? = map[kind.rawValue] else { return .feed }
        return StravaVisibility(rawValue: raw) ?? .feed
    }

    static let stravaVisibilityKey = "strava_visibility"

    /// Settings › Workout "Hold countdown": `preferences.hold_countdown_s`, the seconds to get ready after Start on a
    /// timed set before its hold starts (0: off). 5 unless set; clamped to `holdCountdownRange`.
    var holdCountdownS: Int {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: preferences),
              case .number(let seconds)? = prefs[Self.holdCountdownKey] else { return Self.defaultHoldCountdownS }
        return Self.clampHoldCountdown(seconds)
    }

    static let holdCountdownKey = "hold_countdown_s"
    static let defaultHoldCountdownS = 5
    static let holdCountdownRange = 0...30

    /// Whole seconds within `holdCountdownRange`.
    static func clampHoldCountdown(_ seconds: Double) -> Int {
        guard seconds.isFinite else { return defaultHoldCountdownS }
        let range = holdCountdownRange
        return Int(min(max(seconds.rounded(), Double(range.lowerBound)), Double(range.upperBound)))
    }

    /// The profile picked for `localDate` (YYYY-MM-DD), if the pick is for that date.
    func pickedProfileId(on localDate: String) -> UUID? {
        guard todayProfileDate == localDate else { return nil }
        return todayProfileId.flatMap(UUID.init(uuidString:))
    }
    var formatter: UnitFormatter { UnitFormatter(system: unitSystem) }

    var notificationPrefs: NotificationPrefs { NotificationPrefs(json: notifications) }

    static func find(id: UUID, in context: ModelContext) throws -> UserSettings? {
        var d = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The user's settings row. If none exists yet, inserts defaults stamped at the epoch and
    /// not dirty, so any row the server already holds wins on the first pull and defaults are
    /// only pushed once the user edits something.
    static func current(userId: UUID, in context: ModelContext) throws -> UserSettings {
        if let s = try find(id: userId, in: context) { return s }
        let epoch = Date(timeIntervalSince1970: 0)
        let s = UserSettings(id: userId, createdAt: epoch, updatedAt: epoch, needsSync: false)
        context.insert(s)
        return s
    }
}

extension UserSettings {
    /// True until the server's row has been pulled: this one holds defaults (`current`) and any edits made on top of them.
    /// The server creates a settings row with every account, so there is always a real one to wait for.
    var isPlaceholder: Bool { serverSeq == 0 }

    /// `server` with the columns, and the keys inside `preferences` and `notifications`, that differ here from a new row's
    /// defaults. The rest was never chosen by the user on this install.
    fileprivate func editsMerged(into server: Row) -> Row {
        var defaults = UserSettings(id: id).toRow()
        // The first notification edit writes every preference, so the untouched ones are compared with their defaults.
        defaults["notifications"] = try? JSONDecoder().decode(JSONValue.self, from: NotificationPrefs.defaults.merged(into: Data()))
        var local = toRow()
        if notifications.isEmpty { local["notifications"] = defaults["notifications"] }
        var merged = server
        for (column, value) in local where syncColumns()[column] == nil {
            merged[column] = Self.merge(value, over: server[column], default: defaults[column])
        }
        return merged
    }

    private static func merge(_ local: JSONValue, over server: JSONValue?, default base: JSONValue?) -> JSONValue? {
        if local == base { return server }
        guard case .object(let localKeys) = local, case .object(var keys)? = server else { return local }
        for (key, value) in localKeys {
            keys[key] = merge(value, over: keys[key], default: base?.objectValue?[key])
        }
        return .object(keys)
    }
}

extension UserSettings: SyncRecord {
    static let tableName = "user_settings"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["units"] = .string(units)
        row["timezone"] = .string(timezone)
        row["sex"] = .from(sex)
        row["birth_year"] = .from(birthYear)
        row["training_status"] = .string(trainingStatus)
        row["preferred_training_time"] = .string(preferredTrainingTime)
        row["hr_rest"] = .from(hrRest)
        row["hr_max"] = .from(hrMax)
        row["protein_g_per_kg"] = .number(proteinGPerKg)
        row["bar_kg"] = .number(barKg)
        row["dumbbell_increment_kg"] = .number(dumbbellIncrementKg)
        row["cable_increment_kg"] = .from(cableIncrementKg)
        row["machine_increment_kg"] = .from(machineIncrementKg)
        if let todayProfileDate, let todayProfileId {
            row["today_profile"] = .object(["date": .string(todayProfileDate), "profile_id": .string(todayProfileId)])
        } else {
            row["today_profile"] = .null
        }
        row["plates"] = (try? JSONValue.encode(plates)) ?? .array([])
        row["bands"] = (try? JSONValue.encode(bands)) ?? .array([])
        row["default_rest_s"] = .from(defaultRestS)
        row["preferences"] = (try? JSONDecoder().decode(JSONValue.self, from: preferences)) ?? .object([:])
        row["notifications"] = notifications.isEmpty ? .null : ((try? JSONDecoder().decode(JSONValue.self, from: notifications)) ?? .null)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        if let existing, existing.isPlaceholder, existing.needsSync {
            // Settings changed before the first download: the server's row is the base, and only what was changed goes on top.
            let editedAt = max(existing.updatedAt, incoming)
            let merged = existing.editsMerged(into: row)
            existing.needsSync = false
            try apply(row: merged, in: context)
            existing.touch(at: editedAt)
            return
        }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let s = existing ?? {
            let s = UserSettings(id: id)
            context.insert(s)
            return s
        }()
        s.units = row.string("units") ?? "metric"
        s.timezone = row.string("timezone") ?? "Australia/Sydney"
        s.sex = row.string("sex")
        s.birthYear = row.int("birth_year")
        s.trainingStatus = row.string("training_status") ?? "trained"
        s.preferredTrainingTime = row.string("preferred_training_time") ?? "07:00"
        s.hrRest = row.double("hr_rest")
        s.hrMax = row.double("hr_max")
        s.proteinGPerKg = row.double("protein_g_per_kg") ?? 1.6
        s.barKg = row.double("bar_kg") ?? 20
        s.dumbbellIncrementKg = row.double("dumbbell_increment_kg") ?? UserSettings.defaultDumbbellIncrementKg
        // Nullable: null clears the step, a row from a server without the columns leaves them alone.
        if row["cable_increment_kg"] != nil { s.cableIncrementKg = row.double("cable_increment_kg") }
        if row["machine_increment_kg"] != nil { s.machineIncrementKg = row.double("machine_increment_kg") }
        if case .object(let pick)? = row["today_profile"], case .string(let date)? = pick["date"],
           case .string(let profileId)? = pick["profile_id"] {
            s.todayProfileDate = date
            s.todayProfileId = profileId
        } else {
            s.todayProfileDate = nil
            s.todayProfileId = nil
        }
        s.plates = row.json("plates", as: [PlateSpec].self) ?? UserSettings.defaultPlates
        s.bands = row.json("bands", as: [BandSpec].self) ?? UserSettings.defaultBands
        s.defaultRestS = row.int("default_rest_s") ?? 120
        let prefs = row.json("preferences", as: JSONValue.self) ?? .object([:])
        s.preferences = (try? JSONEncoder().encode(prefs)) ?? Data("{}".utf8)
        // A JSON object (or one sent as a JSON string, like D1 TEXT); null clears it; a missing key leaves it alone.
        if row["notifications"] != nil {
            if let object = row.json("notifications", as: JSONValue.self)?.objectValue {
                s.notifications = (try? JSONEncoder().encode(JSONValue.object(object))) ?? Data()
            } else {
                s.notifications = Data()
            }
        }
        s.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [UserSettings] {
        try context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [UserSettings] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
