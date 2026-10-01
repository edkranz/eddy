import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct HistoryStoreTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    var store: HistoryStore { HistoryStore(context: context) }

    init() throws { container = try HistoryFixtures.container() }

    @Test func progressSetsSkipDeletedAndUnfinishedRowsAndAreOrdered() throws {
        HistoryFixtures.exercise("bench", name: "Bench", in: context)
        let later = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-08T22:00:00.000Z"), in: context)
        let earlier = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), in: context)
        let unfinished = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-10T22:00:00.000Z"), ended: false, in: context)
        let deletedWorkout = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-11T22:00:00.000Z"), in: context)
        deletedWorkout.deletedAt = .now

        let laterWex = HistoryFixtures.workoutExercise(later, exerciseId: "bench", in: context)
        HistoryFixtures.set(laterWex, sort: 1, weightKg: 105, reps: 3, in: context)
        HistoryFixtures.set(laterWex, sort: 0, weightKg: 100, reps: 5, in: context)
        HistoryFixtures.set(laterWex, sort: 2, weightKg: 300, reps: 1, in: context).deletedAt = .now
        HistoryFixtures.set(HistoryFixtures.workoutExercise(earlier, exerciseId: "bench", in: context), sort: 0, weightKg: 90, reps: 8, in: context)
        HistoryFixtures.workoutExercise(earlier, exerciseId: "bench", sort: 1, in: context).deletedAt = .now
        HistoryFixtures.set(HistoryFixtures.workoutExercise(unfinished, exerciseId: "bench", in: context), sort: 0, weightKg: 200, reps: 1, in: context)
        HistoryFixtures.set(HistoryFixtures.workoutExercise(deletedWorkout, exerciseId: "bench", in: context), sort: 0, weightKg: 250, reps: 1, in: context)

        let sets = try store.progressSets(exerciseId: "bench")
        #expect(sets.map(\.weightKg) == [90, 100, 105])
        #expect(sets.first?.workoutId == earlier.id.uuidString)
    }

    @Test func bodyweightsAreLiveWeightMeasurementsInTimeOrder() throws {
        HistoryFixtures.bodyweight(82, at: try HistoryFixtures.date("2026-09-05T00:00:00.000Z"), in: context)
        HistoryFixtures.bodyweight(80, at: try HistoryFixtures.date("2026-08-01T00:00:00.000Z"), in: context)
        HistoryFixtures.bodyweight(10, at: try HistoryFixtures.date("2026-08-02T00:00:00.000Z"), in: context).deletedAt = .now
        context.insert(BodyMeasurement(id: UUIDv7.make(), kind: "waist", value: 80, unit: "cm", at: .now))
        #expect(try store.bodyweights().map(\.kg) == [80, 82])
    }

    @Test func summaryListsPRsForTheFinishedWorkoutOnly() throws {
        HistoryFixtures.exercise("bench", name: "Bench", in: context)
        let first = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), in: context)
        HistoryFixtures.set(HistoryFixtures.workoutExercise(first, exerciseId: "bench", in: context), sort: 0, weightKg: 100, reps: 5, rir: 2, in: context)
        let second = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-08T22:00:00.000Z"), in: context)
        let wex = HistoryFixtures.workoutExercise(second, exerciseId: "bench", in: context)
        HistoryFixtures.set(wex, sort: 0, weightKg: 105, reps: 5, rir: 2, in: context)
        HistoryFixtures.set(wex, sort: 1, weightKg: 200, reps: 5, rir: 2, in: context).deletedAt = .now

        let firstHits = try PRSummaryLoader.hits(workoutId: first.id, store: store)
        let secondHits = try PRSummaryLoader.hits(workoutId: second.id, store: store)
        #expect(firstHits.isEmpty)
        #expect(secondHits.map(\.label).contains("Heaviest weight: 105 kg"))
        #expect(secondHits.allSatisfy { $0.exerciseName == "Bench" })
    }
}
