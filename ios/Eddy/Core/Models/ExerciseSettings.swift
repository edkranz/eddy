import Foundation
import SwiftData

/// Whether the athlete wants an exercise chosen less or more often (`user_exercise_settings.preference`).
enum ExercisePreference: String, Codable, CaseIterable, Sendable {
    case avoid, prefer
}

/// Table `user_exercise_settings` (migration 0025): the athlete's rules for one exercise, one live row per exercise.
/// The coach writes them; the app shows them and keeps them in sync. A nil field means "no rule".
///
/// `ignoreNextTarget` and `suppressWarnings` are the coach's switches. The server rejects a row that sets either
/// without a non-empty `reason` in the same row (`invalid_exercise_settings`), so anything that switches one on
/// must set `reason` in the same edit (`hasRequiredReason`).
@Model
final class ExerciseSettings {
    #Index<ExerciseSettings>([\.exerciseId], [\.needsSync])
    @Attribute(.unique) var id: UUID
    var exerciseId: String
    var repsMin: Int?
    var repsMax: Int?
    var loadIncrementKg: Double?
    var ignoreNextTarget: Bool
    /// Warning codes switched off for this exercise (`ExerciseSettings.suppressibleCodes`).
    var suppressWarnings: [String]
    /// `ExercisePreference` raw value, or nil.
    var preferenceRaw: String?
    /// Days between max tests, 7...56; nil: no reminder.
    var maxTestIntervalDays: Int?
    var reason: String?
    /// The athlete's standing form note (how they do this exercise right now), when they wrote it and when the coach
    /// last acknowledged it (migration 0032). The coach can acknowledge or clear it; only the athlete writes it.
    var athleteNote: String?
    var athleteNoteAt: Date?
    var athleteNoteAckAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    /// The codes a coach may suppress (backend `SUPPRESSIBLE_CODES`); safety codes are not among them.
    static let suppressibleCodes = ["equipment_missing", "e1rm_stall", "rir_drift", "no_deload_8w"]
    static let reasonMaxLength = 300
    static let athleteNoteMaxLength = 1000
    static let maxTestIntervalRange = 7...56

    init(id: UUID = UUIDv7.make(), exerciseId: String, repsMin: Int? = nil, repsMax: Int? = nil,
         loadIncrementKg: Double? = nil, ignoreNextTarget: Bool = false, suppressWarnings: [String] = [],
         preference: ExercisePreference? = nil, maxTestIntervalDays: Int? = nil, reason: String? = nil,
         now: Date = .now) {
        self.id = id
        self.exerciseId = exerciseId
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.loadIncrementKg = loadIncrementKg
        self.ignoreNextTarget = ignoreNextTarget
        self.suppressWarnings = suppressWarnings
        self.preferenceRaw = preference?.rawValue
        self.maxTestIntervalDays = maxTestIntervalDays
        self.reason = reason
        self.athleteNote = nil
        self.athleteNoteAt = nil
        self.athleteNoteAckAt = nil
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var preference: ExercisePreference? {
        get { preferenceRaw.flatMap(ExercisePreference.init(rawValue:)) }
        set { preferenceRaw = newValue?.rawValue }
    }

    /// False when a switch is on without a reason: the server would refuse the row.
    var hasRequiredReason: Bool {
        guard ignoreNextTarget || !suppressWarnings.isEmpty else { return true }
        return !(reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func find(id: UUID, in context: ModelContext) throws -> ExerciseSettings? {
        var d = FetchDescriptor<ExerciseSettings>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The live row for an exercise, if it has one.
    static func forExercise(_ exerciseId: String, in context: ModelContext) throws -> ExerciseSettings? {
        var d = FetchDescriptor<ExerciseSettings>(
            predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension ExerciseSettings: SyncRecord {
    static let tableName = "user_exercise_settings"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["exercise_id"] = .string(exerciseId)
        row["reps_min"] = .from(repsMin)
        row["reps_max"] = .from(repsMax)
        row["load_increment_kg"] = .from(loadIncrementKg)
        row["ignore_next_target"] = .bool(ignoreNextTarget)
        row["suppress_warnings"] = .array(suppressWarnings.map(JSONValue.string))
        row["preference"] = .from(preferenceRaw)
        row["max_test_interval_days"] = .from(maxTestIntervalDays)
        row["reason"] = .from(reason)
        row["athlete_note"] = .from(athleteNote)
        row["athlete_note_at"] = .from(athleteNoteAt)
        row["athlete_note_ack_at"] = .from(athleteNoteAckAt)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let exerciseId = try row.requireString("exercise_id")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }

        // A local live row for the same exercise under another id (made before the first pull after a reinstall, or on
        // a second iPhone): the server row wins (one live row per exercise); the local copy becomes a local-only
        // tombstone and its "duplicate" rejection is cleared. Its unpushed settings move onto the winner below.
        var unpushed: ExerciseSettings?
        if row.date("deleted_at") == nil {
            let duplicates = try context.fetch(FetchDescriptor<ExerciseSettings>(
                predicate: #Predicate { $0.exerciseId == exerciseId && $0.id != id && $0.deletedAt == nil }))
            unpushed = duplicates.filter(\.needsSync).max { $0.updatedAt < $1.updatedAt }
            for duplicate in duplicates {
                duplicate.deletedAt = .now
                duplicate.needsSync = false
                if let rejection = try RejectedChange.find(table: tableName, id: duplicate.syncId, in: context) {
                    context.delete(rejection)
                }
            }
        }

        let s = existing ?? {
            let s = ExerciseSettings(id: id, exerciseId: exerciseId)
            context.insert(s)
            return s
        }()
        s.exerciseId = exerciseId
        s.repsMin = row.int("reps_min")
        s.repsMax = row.int("reps_max")
        s.loadIncrementKg = RowField.double(row, "load_increment_kg")
        s.ignoreNextTarget = row.bool("ignore_next_target") ?? false
        s.suppressWarnings = row.json("suppress_warnings", as: [String].self) ?? []
        s.preference = row.string("preference").flatMap(ExercisePreference.init(rawValue:))
        s.maxTestIntervalDays = row.int("max_test_interval_days")
        s.reason = row.string("reason")
        s.athleteNote = row.string("athlete_note")
        s.athleteNoteAt = row.date("athlete_note_at")
        s.athleteNoteAckAt = row.date("athlete_note_ack_at")
        s.applySyncColumns(row)
        if let unpushed, s.takeAthleteSettings(from: unpushed, serverUpdatedAt: incoming) {
            s.touch(at: max(.now, incoming.addingTimeInterval(0.001)))
        }
    }

    /// Copies the athlete's own settings (rep range, load step, avoid or prefer, max-test interval; never the coach's
    /// switches) from an unpushed duplicate: each one this row leaves empty, and each one the duplicate set after
    /// this row was written. The rep range moves as a pair, so it stays a valid range. True when anything changed.
    private func takeAthleteSettings(from local: ExerciseSettings, serverUpdatedAt: Date) -> Bool {
        let newer = local.updatedAt > serverUpdatedAt
        var changed = false
        func take<T: Equatable>(_ mine: ReferenceWritableKeyPath<ExerciseSettings, T?>) {
            guard let value = local[keyPath: mine], newer || self[keyPath: mine] == nil, self[keyPath: mine] != value else { return }
            self[keyPath: mine] = value
            changed = true
        }
        let localRange = local.repsMin != nil || local.repsMax != nil
        if localRange, newer || (repsMin == nil && repsMax == nil), (repsMin, repsMax) != (local.repsMin, local.repsMax) {
            repsMin = local.repsMin
            repsMax = local.repsMax
            changed = true
        }
        take(\.loadIncrementKg)
        take(\.preferenceRaw)
        take(\.maxTestIntervalDays)
        return changed
    }

    static func fetchDirty(in context: ModelContext) throws -> [ExerciseSettings] {
        try context.fetch(FetchDescriptor<ExerciseSettings>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [ExerciseSettings] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<ExerciseSettings>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
