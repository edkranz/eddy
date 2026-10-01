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

    @Test func registryCoversEveryM1Table() {
        #expect(SyncRegistry.types.map { $0.tableName } == [
            "user_settings", "equipment_profiles", "exercises", "routine_folders", "routines",
            "workouts", "workout_exercises", "sets",
        ])
        #expect(SyncRegistry.type(forTable: "sets") == WorkoutSet.self)
        #expect(SyncRegistry.type(forTable: "planned_workouts") == nil)
    }
}
