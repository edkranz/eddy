import Foundation
import SwiftData

/// A grease-the-groove program (table `gtg_programs`, M8): prompts every `intervalMin` minutes inside a daily local
/// window on ISO weekdays. The window never crosses midnight (`windowEnd` is after `windowStart`).
@Model
final class GTGProgram {
    #Index<GTGProgram>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var exerciseId: String
    var repsPerSet: Int
    var windowStart: String          // "HH:MM" local
    var windowEnd: String            // "HH:MM" local
    var intervalMin: Int
    var weekdays: [Int]              // ISO 1 = Monday … 7 = Sunday
    var active: Bool
    var currentMax: Int?
    var maxTestedAt: Date?
    /// Notifications §9.4: a manual pause ("Pause until tomorrow", or Claude's update_gtg_program). Prompts before it
    /// are skipped; a past instant behaves like nil.
    var pausedUntil: Date?
    /// Notifications §9.8: `GTGScheduleMode` raw value ("rest" or "fit_window"). The default lets SwiftData add the
    /// column to stores created before it existed.
    var scheduleMode: String = "rest"
    /// fit_window never spaces prompts closer than this many minutes (or the interval, if shorter).
    var minSpacingMin: Int = 30
    /// Spec §6: days between max tests (7–60). The default lets SwiftData add the column to older stores.
    var maxTestIntervalDays: Int = 14
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), exerciseId: String, repsPerSet: Int,
         windowStart: String = "09:00", windowEnd: String = "17:00", intervalMin: Int = 60,
         weekdays: [Int] = [1, 2, 3, 4, 5], active: Bool = true,
         currentMax: Int? = nil, maxTestedAt: Date? = nil,
         scheduleMode: GTGScheduleMode = .rest, minSpacingMin: Int = GTGSchedule.defaultMinSpacingMin,
         maxTestIntervalDays: Int = GTGMath.defaultMaxTestIntervalDays, now: Date = .now) {
        self.id = id
        self.exerciseId = exerciseId
        self.repsPerSet = repsPerSet
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.intervalMin = intervalMin
        self.weekdays = Array(Set(weekdays)).sorted()
        self.active = active
        self.currentMax = currentMax
        self.maxTestedAt = maxTestedAt
        self.scheduleMode = scheduleMode.rawValue
        self.minSpacingMin = minSpacingMin
        self.maxTestIntervalDays = maxTestIntervalDays
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var scheduleModeValue: GTGScheduleMode { GTGScheduleMode(rawValue: scheduleMode) ?? .rest }

    /// Spec §6: a max test is due (`GTGMath.maxTestDue`); never for a deleted program.
    func maxTestDue(now: Date = .now) -> Bool {
        deletedAt == nil && GTGMath.maxTestDue(maxTestedAt: maxTestedAt, intervalDays: maxTestIntervalDays, active: active,
                                               pausedUntil: pausedUntil, now: now)
    }

    static func find(id: UUID, in context: ModelContext) throws -> GTGProgram? {
        var d = FetchDescriptor<GTGProgram>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension GTGProgram: SyncRecord {
    static let tableName = "gtg_programs"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["exercise_id"] = .string(exerciseId)
        row["reps_per_set"] = .from(repsPerSet)
        row["window_start"] = .string(windowStart)
        row["window_end"] = .string(windowEnd)
        row["interval_min"] = .from(intervalMin)
        row["weekdays"] = .array(Array(Set(weekdays)).sorted().map { .number(Double($0)) })
        row["active"] = .bool(active)
        row["current_max"] = .from(currentMax)
        row["max_tested_at"] = .from(maxTestedAt)
        row["paused_until"] = .from(pausedUntil)
        row["schedule_mode"] = .string(scheduleModeValue.rawValue)
        row["min_spacing_min"] = .from(GTGSchedule.clampedMinSpacing(minSpacingMin))
        row["max_test_interval_days"] = .from(GTGMath.clampedMaxTestInterval(maxTestIntervalDays))
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let target = existing ?? {
            let p = GTGProgram(id: id, exerciseId: "", repsPerSet: 1, now: incoming)
            context.insert(p)
            return p
        }()
        target.exerciseId = row.string("exercise_id") ?? target.exerciseId
        target.repsPerSet = RowField.int(row, "reps_per_set") ?? target.repsPerSet
        target.windowStart = row.string("window_start") ?? target.windowStart
        target.windowEnd = row.string("window_end") ?? target.windowEnd
        target.intervalMin = RowField.int(row, "interval_min") ?? target.intervalMin
        if let days = row["weekdays"]?.arrayValue ?? row.json("weekdays", as: [JSONValue].self) {
            target.weekdays = Array(Set(days.compactMap(\.intValue))).sorted()
        }
        target.active = row.bool("active") ?? target.active
        target.currentMax = RowField.int(row, "current_max")
        target.maxTestedAt = row.date("max_tested_at")
        target.pausedUntil = row.date("paused_until")
        // Notifications §9.8: a row without these (an older server) keeps the local values.
        target.scheduleMode = row.string("schedule_mode") ?? target.scheduleMode
        target.minSpacingMin = RowField.int(row, "min_spacing_min") ?? target.minSpacingMin
        target.maxTestIntervalDays = RowField.int(row, "max_test_interval_days") ?? target.maxTestIntervalDays
        target.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [GTGProgram] {
        try context.fetch(FetchDescriptor<GTGProgram>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [GTGProgram] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<GTGProgram>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
