import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutEditorTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws { container = try HistoryFixtures.container() }

    @Test func deleteTombstonesTheWorkoutAndEveryChild() throws {
        let workout = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), in: context)
        let a = HistoryFixtures.workoutExercise(workout, exerciseId: "bench", sort: 0, in: context)
        let b = HistoryFixtures.workoutExercise(workout, exerciseId: "row", sort: 1, in: context)
        let sets = [
            HistoryFixtures.set(a, sort: 0, weightKg: 100, reps: 5, in: context),
            HistoryFixtures.set(a, sort: 1, weightKg: 100, reps: 5, in: context),
            HistoryFixtures.set(b, sort: 0, weightKg: 60, reps: 10, in: context),
        ]
        try context.save()

        try WorkoutEditor.delete(workoutId: workout.id, in: context)

        #expect(workout.deletedAt != nil && workout.needsSync)
        #expect([a, b].allSatisfy { $0.deletedAt != nil && $0.needsSync })
        #expect(sets.allSatisfy { $0.deletedAt != nil && $0.needsSync })
        #expect(try HistoryStore(context: context).finishedWorkouts().isEmpty)
    }

    @Test func applyWritesOnlyChangedFieldsSoUnitsNeverDrift() throws {
        let workout = HistoryFixtures.workout(start: .now, in: context)
        let set = HistoryFixtures.set(HistoryFixtures.workoutExercise(workout, exerciseId: "bench", in: context),
                                      sort: 0, weightKg: 100, reps: 5, rir: 2, in: context)
        set.rirEstimated = true
        let original = SetDraft(set, trackingType: "weight_reps", imperial: true)
        #expect(original.weight == "220.5")

        var draft = original
        draft.reps = "6"
        try WorkoutEditor.apply(draft, original: original, to: set, trackingType: "weight_reps", imperial: true, in: context)
        #expect(set.weightKg == 100)
        #expect(set.reps == 6)
        #expect(set.rirEstimated)
        #expect(set.needsSync)

        var heavier = SetDraft(set, trackingType: "weight_reps", imperial: true)
        let before = heavier
        heavier.weight = "225"
        heavier.rir = "1"
        try WorkoutEditor.apply(heavier, original: before, to: set, trackingType: "weight_reps", imperial: true, in: context)
        #expect(abs((set.weightKg ?? 0) - 102.05828325) < 1e-6)
        #expect(set.rir == 1)
        #expect(set.rirEstimated == false)
    }

    @Test func bodyweightWeightFieldEditsAddedLoad() throws {
        let workout = HistoryFixtures.workout(start: .now, in: context)
        let set = HistoryFixtures.set(HistoryFixtures.workoutExercise(workout, exerciseId: "pullup", in: context),
                                      sort: 0, addedKg: 10, reps: 5, in: context)
        let original = SetDraft(set, trackingType: "bodyweight_reps", imperial: false)
        var draft = original
        draft.weight = "12,5"
        try WorkoutEditor.apply(draft, original: original, to: set, trackingType: "bodyweight_reps", imperial: false, in: context)
        #expect(set.addedKg == 12.5)
        #expect(set.weightKg == nil)
    }

    @Test func invalidInputThrowsAndLeavesTheSetUntouched() throws {
        let workout = HistoryFixtures.workout(start: .now, in: context)
        let set = HistoryFixtures.set(HistoryFixtures.workoutExercise(workout, exerciseId: "bench", in: context),
                                      sort: 0, weightKg: 100, reps: 5, rir: 2, in: context)
        let updatedAt = set.updatedAt
        let original = SetDraft(set, trackingType: "weight_reps", imperial: false)
        for (field, value) in [("reps", "five"), ("RIR", "7"), ("weight", "-5")] {
            var draft = original
            switch field {
            case "reps": draft.reps = value
            case "RIR": draft.rir = value
            default: draft.weight = value
            }
            #expect(throws: WorkoutEditError.invalidNumber(field: field)) {
                try WorkoutEditor.apply(draft, original: original, to: set, trackingType: "weight_reps", imperial: false, in: context)
            }
        }
        #expect(set.reps == 5 && set.rir == 2 && set.weightKg == 100)
        #expect(set.updatedAt == updatedAt)
    }

    @Test func detailsRejectEmptyNamesAndBackwardsTimes() throws {
        let start = try HistoryFixtures.date("2026-09-01T22:00:00.000Z")
        let workout = HistoryFixtures.workout(start: start, in: context)
        #expect(throws: WorkoutEditError.emptyName) {
            try WorkoutEditor.updateDetails(workout, name: "  ", notes: "", startedAt: start, endedAt: start, in: context)
        }
        #expect(throws: WorkoutEditError.endBeforeStart) {
            try WorkoutEditor.updateDetails(workout, name: "Push", notes: "", startedAt: start, endedAt: start.addingTimeInterval(-60), in: context)
        }
        try WorkoutEditor.updateDetails(workout, name: " Push ", notes: "felt good", startedAt: start, endedAt: start.addingTimeInterval(3000), in: context)
        #expect(workout.name == "Push")
        #expect(workout.notes == "felt good")
        #expect(workout.needsSync)
    }
}
