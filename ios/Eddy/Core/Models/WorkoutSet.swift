import Foundation
import SwiftData

/// Table `sets`.
@Model
final class WorkoutSet {
    #Index<WorkoutSet>([\.workoutExerciseId], [\.needsSync])
    @Attribute(.unique) var id: UUID
    var workoutExerciseId: UUID
    var sort: Int
    var type: String
    var side: String?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var reps: Int?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    /// 0…5, where 5 means "5+".
    var rir: Int?
    var rirEstimated: Bool
    var completedAt: Date?
    var isMaxTest: Bool
    /// Local only: targets copied from the routine or plan (`SetTargets`), shown as placeholders and logged by a tick
    /// on an empty field. Never synced: `toRow` leaves them out.
    var targetRepsMin: Int?
    var targetRepsMax: Int?
    var targetReps: Int?
    var targetRir: Int?
    var targetWeightKg: Double?
    var targetAddedKg: Double?
    var targetAssistKg: Double?
    /// "Bodyweight" picked from the load menu: no added or assisted load, not even last time's.
    var targetBodyweightOnly: Bool?
    var targetHoldS: Double?
    var targetDurationS: Double?
    var targetDistanceM: Double?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), workoutExerciseId: UUID, sort: Int, type: SetType = .normal,
         side: SetSide? = nil, weightKg: Double? = nil, addedKg: Double? = nil, assistKg: Double? = nil,
         reps: Int? = nil, holdS: Double? = nil, durationS: Double? = nil, distanceM: Double? = nil,
         rir: Int? = nil, completedAt: Date? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.workoutExerciseId = workoutExerciseId; self.sort = sort; self.type = type.rawValue
        self.side = side?.rawValue; self.weightKg = weightKg; self.addedKg = addedKg; self.assistKg = assistKg
        self.reps = reps; self.holdS = holdS; self.durationS = durationS; self.distanceM = distanceM
        self.rir = rir; self.rirEstimated = false; self.completedAt = completedAt; self.isMaxTest = false
        self.targetRepsMin = nil; self.targetRepsMax = nil; self.targetReps = nil; self.targetRir = nil
        self.targetWeightKg = nil; self.targetAddedKg = nil; self.targetAssistKg = nil; self.targetBodyweightOnly = nil
        self.targetHoldS = nil; self.targetDurationS = nil; self.targetDistanceM = nil
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0
        self.needsSync = needsSync
    }

    var setType: SetType {
        get { SetType(rawValue: type) ?? .normal }
        set { type = newValue.rawValue }
    }
    var setSide: SetSide? {
        get { side.flatMap(SetSide.init(rawValue:)) }
        set { side = newValue?.rawValue }
    }
    var isCompleted: Bool { completedAt != nil }

    static func find(id: UUID, in context: ModelContext) throws -> WorkoutSet? {
        var d = FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Live (non-deleted) sets of a workout exercise in display order.
    static func forExercise(_ workoutExerciseId: UUID, in context: ModelContext) throws -> [WorkoutSet] {
        try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.workoutExerciseId == workoutExerciseId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }
}

extension WorkoutSet: SyncRecord {
    static let tableName = "sets"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["workout_exercise_id"] = .from(workoutExerciseId)
        row["sort"] = .from(sort)
        row["type"] = .string(type)
        row["side"] = .from(side)
        row["weight_kg"] = .from(weightKg)
        row["added_kg"] = .from(addedKg)
        row["assist_kg"] = .from(assistKg)
        row["reps"] = .from(reps)
        row["hold_s"] = .from(holdS)
        row["duration_s"] = .from(durationS)
        row["distance_m"] = .from(distanceM)
        row["rir"] = .from(rir)
        row["rir_estimated"] = .bool(rirEstimated)
        row["completed_at"] = .from(completedAt)
        row["is_max_test"] = .bool(isMaxTest)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let wexId = try row.requireUUID("workout_exercise_id")
        let s = existing ?? {
            let s = WorkoutSet(id: id, workoutExerciseId: wexId, sort: 0)
            context.insert(s)
            return s
        }()
        s.workoutExerciseId = wexId
        s.sort = row.int("sort") ?? 0
        s.type = row.string("type") ?? SetType.normal.rawValue
        s.side = row.string("side")
        s.weightKg = row.double("weight_kg")
        s.addedKg = row.double("added_kg")
        s.assistKg = row.double("assist_kg")
        s.reps = row.int("reps")
        s.holdS = row.double("hold_s")
        s.durationS = row.double("duration_s")
        s.distanceM = row.double("distance_m")
        s.rir = row.int("rir")
        s.rirEstimated = row.bool("rir_estimated") ?? false
        s.completedAt = row.date("completed_at")
        s.isMaxTest = row.bool("is_max_test") ?? false
        s.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [WorkoutSet] {
        try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [WorkoutSet] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
