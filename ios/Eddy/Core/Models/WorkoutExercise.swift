import Foundation
import SwiftData

/// Table `workout_exercises`.
@Model
final class WorkoutExercise {
    #Index<WorkoutExercise>([\.workoutId], [\.exerciseId], [\.needsSync])
    @Attribute(.unique) var id: UUID
    var workoutId: UUID
    var exerciseId: String
    var sort: Int
    var superset: String?
    var notes: String?
    /// The athlete (or coach) left this exercise out of trend and progression maths (migration 0026). The default lets
    /// SwiftData add the column to older stores.
    var excludeFromTrends: Bool = false
    /// The plan's cue for this exercise, kept apart from the athlete's own `notes` (migration 0026).
    var planNotes: String?
    /// Local only (not a D1 column): built from the plan's doc, not added by the athlete. A coach's change to the plan
    /// replaces untouched plan exercises and leaves the athlete's own. The default lets SwiftData add the column to
    /// older stores; a workout from before it reads as all the athlete's, which no change touches.
    var fromPlan: Bool = false
    /// Not stored: a coach's change brought this exercise in ("Coach changed" on its card). `WorkoutSession` owns the
    /// set of marked exercises and puts it back on every fetch; a tick on the exercise clears it.
    @Transient var coachChanged: Bool = false
    /// Local only (not a D1 column): rest seconds for this exercise during a live workout.
    var restS: Int?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), workoutId: UUID, exerciseId: String, sort: Int, superset: String? = nil,
         notes: String? = nil, restS: Int? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.workoutId = workoutId; self.exerciseId = exerciseId; self.sort = sort
        self.superset = superset; self.notes = notes; self.restS = restS; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    static func find(id: UUID, in context: ModelContext) throws -> WorkoutExercise? {
        var d = FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Live (non-deleted) exercises of a workout in display order.
    static func forWorkout(_ workoutId: UUID, in context: ModelContext) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.workoutId == workoutId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }
}

extension WorkoutExercise: SyncRecord {
    static let tableName = "workout_exercises"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["workout_id"] = .from(workoutId)
        row["exercise_id"] = .string(exerciseId)
        row["sort"] = .from(sort)
        row["superset"] = .from(superset)
        row["notes"] = .from(notes)
        row["exclude_from_trends"] = .bool(excludeFromTrends)
        row["plan_notes"] = .from(planNotes)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let workoutId = try row.requireUUID("workout_id")
        let e = existing ?? {
            let e = WorkoutExercise(id: id, workoutId: workoutId, exerciseId: "", sort: 0)
            context.insert(e)
            return e
        }()
        e.workoutId = workoutId
        e.exerciseId = row.string("exercise_id") ?? ""
        e.sort = row.int("sort") ?? 0
        e.superset = row.string("superset")
        e.notes = row.string("notes")
        // A row from a server without these columns leaves them alone.
        if let v = row["exclude_from_trends"] { e.excludeFromTrends = v.boolValue ?? false }
        if row["plan_notes"] != nil { e.planNotes = row.string("plan_notes") }
        e.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [WorkoutExercise] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
