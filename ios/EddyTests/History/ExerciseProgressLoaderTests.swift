import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ExerciseProgressLoaderTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    var store: HistoryStore { HistoryStore(context: context) }

    init() throws { container = try HistoryFixtures.container() }

    @Test func loadExerciseOffersAllChartsAndPRs() throws {
        HistoryFixtures.exercise("bench", name: "Bench", in: context)
        let w = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), in: context)
        HistoryFixtures.set(HistoryFixtures.workoutExercise(w, exerciseId: "bench", in: context), sort: 0, weightKg: 100, reps: 5, rir: 2, in: context)

        let state = try #require(try ExerciseProgressLoader.load(exerciseId: "bench", store: store))
        #expect(state.metrics == [.e1rm, .bestSet, .volume])
        #expect(state.result.e1rm.map(\.value) == [123.3])
        #expect(state.result.prs.map(\.kind).contains(.bestE1RM))
        #expect(state.needsBodyweight == false)
    }

    @Test func bodyweightExerciseWithoutBodyweightAsksForOne() throws {
        HistoryFixtures.exercise("pushup", name: "Push-up", trackingType: "bodyweight_reps", bwFactor: 0.64, in: context)
        let w = HistoryFixtures.workout(start: .now, in: context)
        HistoryFixtures.set(HistoryFixtures.workoutExercise(w, exerciseId: "pushup", in: context), sort: 0, reps: 20, in: context)

        let state = try #require(try ExerciseProgressLoader.load(exerciseId: "pushup", store: store))
        #expect(state.needsBodyweight)
        #expect(state.metrics == [.bestSet])
        #expect(state.result.prs.map(\.kind) == [.mostRepsAtWeight])
    }

    @Test func holdsOnlyChartBestSet() throws {
        HistoryFixtures.exercise("plank", name: "Plank", trackingType: "hold", in: context)
        let state = try #require(try ExerciseProgressLoader.load(exerciseId: "plank", store: store))
        #expect(state.metrics == [.bestSet])
        #expect(BestSetAxis.label(trackingType: "hold", imperial: false) == "Hold (s)")
    }

    @Test func bestSetAxisUsesDisplayUnits() {
        let point = BestSetPoint(at: .now, workoutId: "w", setId: "s", weightKg: 100, reps: 5, holdS: nil, e1rm: 123.3)
        #expect(abs(BestSetAxis.value(point, trackingType: "weight_reps", imperial: true) - 220.462) < 0.001)
        #expect(BestSetAxis.value(point, trackingType: "bodyweight_reps", imperial: false) == 5)
        #expect(BestSetAxis.label(trackingType: "weight_reps", imperial: true) == "Weight (lb)")
    }

    @Test func unknownExerciseLoadsAsNil() throws {
        #expect(try ExerciseProgressLoader.load(exerciseId: "nope", store: store) == nil)
    }
}
