import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutDetailLoaderTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws { container = try HistoryFixtures.container() }

    @Test func loadsExercisesAndLiveSetsInOrder() throws {
        HistoryFixtures.exercise("bench", name: "Bench Press", in: context)
        HistoryFixtures.exercise("plank", name: "Plank", trackingType: "hold", in: context)
        let workout = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), name: "Push", in: context)
        let plank = HistoryFixtures.workoutExercise(workout, exerciseId: "plank", sort: 1, in: context)
        let bench = HistoryFixtures.workoutExercise(workout, exerciseId: "bench", sort: 0, in: context)
        HistoryFixtures.set(bench, sort: 1, weightKg: 100, reps: 5, rir: 2, in: context)
        HistoryFixtures.set(bench, sort: 0, type: "warmup", weightKg: 60, reps: 10, in: context)
        HistoryFixtures.set(bench, sort: 2, weightKg: 999, reps: 1, in: context).deletedAt = .now
        HistoryFixtures.set(plank, sort: 0, holdS: 45, in: context)

        let detail = try #require(try WorkoutDetailLoader.load(workoutId: workout.id, store: HistoryStore(context: context)))
        #expect(detail.name == "Push")
        #expect(detail.blocks.map(\.exerciseName) == ["Bench Press", "Plank"])
        #expect(detail.blocks[0].lines.map(\.text) == ["W · 60 kg × 10", "100 kg × 5 @ RIR 2"])
        #expect(detail.blocks[1].lines.map(\.text) == ["45 s"])
    }

    @Test func deletedWorkoutLoadsAsNil() throws {
        let workout = HistoryFixtures.workout(start: .now, in: context)
        workout.deletedAt = .now
        #expect(try WorkoutDetailLoader.load(workoutId: workout.id, store: HistoryStore(context: context)) == nil)
    }
}
