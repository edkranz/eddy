import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutModelTests {
    @Test func workoutGraphRoundTrips() throws {
        let context = try makeContext()
        let w = Workout(name: "Push", startedAt: t0, endedAt: t0.addingTimeInterval(3600), createdAt: t0, updatedAt: t0)
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0, superset: "A", notes: "slow", createdAt: t0, updatedAt: t0)
        let s = WorkoutSet(workoutExerciseId: e.id, sort: 0, type: .failure, side: .left, addedKg: 10, reps: 12, rir: 0,
                           completedAt: t0.addingTimeInterval(60), createdAt: t0, updatedAt: t0)
        context.insert(w); context.insert(e); context.insert(s)

        let sRow = s.toRow()
        #expect(sRow["type"] == .string("failure"))
        #expect(sRow["side"] == .string("left"))
        #expect(sRow["added_kg"] == .number(10))
        #expect(sRow["weight_kg"] == .null)
        #expect(sRow["rir_estimated"] == .bool(false))
        #expect(sRow["is_max_test"] == .bool(false))
        #expect(sRow["target_reps_min"] == nil)          // local-only fields never leave the device
        #expect(e.toRow()["rest_s"] == nil)

        let other = try makeContext()
        try Workout.apply(row: w.toRow(), in: other)
        try WorkoutExercise.apply(row: e.toRow(), in: other)
        try WorkoutSet.apply(row: sRow, in: other)
        let w2 = try #require(try Workout.find(id: w.id, in: other))
        #expect(w2.endedAt == t0.addingTimeInterval(3600))
        #expect(w2.source == "app")
        let e2 = try #require(try WorkoutExercise.forWorkout(w.id, in: other).first)
        #expect(e2.superset == "A")
        let s2 = try #require(try WorkoutSet.forExercise(e2.id, in: other).first)
        #expect(s2.setType == .failure)
        #expect(s2.setSide == .left)
        #expect(s2.reps == 12)
        #expect(s2.rir == 0)
    }

    @Test func activeAndRecentQueries() throws {
        let context = try makeContext()
        let done = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(10))
        let live = Workout(name: "Live", startedAt: t0.addingTimeInterval(100))
        let gone = Workout(name: "Gone", startedAt: t0.addingTimeInterval(50), endedAt: t0.addingTimeInterval(60))
        gone.deletedAt = t0
        [done, live, gone].forEach { context.insert($0) }
        try context.save()
        #expect(try Workout.active(in: context)?.name == "Live")
        #expect(try Workout.recentFinished(limit: 5, in: context).map(\.name) == ["Done"])
    }

    @Test func importedWorkoutWithoutEndIsNeverLive() throws {
        let context = try makeContext()
        // A Hevy row synced down with ended_at = NULL (older imports with an empty end_time).
        var row = Workout(name: "Hevy", startedAt: t0, source: "hevy_import", createdAt: t0, updatedAt: t0).toRow()
        row["ended_at"] = .null
        try Workout.apply(row: row, in: context)
        // A store that already holds such a row from before the fix.
        let stale = Workout(name: "Stale Hevy", startedAt: t0.addingTimeInterval(200), source: "hevy_import", needsSync: false)
        context.insert(stale)
        try context.save()

        #expect(try Workout.active(in: context) == nil)
        #expect(!stale.isInProgress)
        let applied = try #require(try Workout.recentFinished(limit: 5, in: context).first { $0.name == "Hevy" })
        #expect(applied.endedAt == t0)
        #expect(!applied.needsSync)
        #expect(try LiveWorkoutHoldback.heldIds(in: context).isEmpty)
        #expect(try WorkoutSession.resume(in: context) == nil)
    }

    @Test func registryCoversEveryM1ToM9Table() {
        #expect(SyncRegistry.types.map { $0.tableName } == [
            "user_settings", "equipment_profiles", "exercises", "routine_folders", "routines",
            "workouts", "workout_exercises", "sets",
            "body_measurements", "progress_photos",
            "user_muscle_overrides",
            "user_exercise_settings",
            "planned_workouts",
            "user_skill_goals", "skill_measurements",
            "activities",
            "gtg_programs", "gtg_sets",
            "foods", "food_logs", "saved_meals",
        ])
        #expect(SyncRegistry.type(forTable: "sets") == WorkoutSet.self)
        #expect(SyncRegistry.type(forTable: "planned_workouts") == PlannedWorkout.self)
    }
}
