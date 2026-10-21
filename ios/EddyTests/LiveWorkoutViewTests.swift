import Foundation
import Testing
@testable import Eddy

@MainActor
struct LiveWorkoutViewTests {
    func sets(_ types: [SetType]) -> [WorkoutSet] {
        let wex = UUID()
        return types.enumerated().map { WorkoutSet(workoutExerciseId: wex, sort: $0.offset, type: $0.element) }
    }

    @Test func aCueSaysWhetherItCameFromThePlanOrTheRoutine() {
        #expect(LiveWorkoutView.cueText("Slow tempo", fromPlan: true) == "Plan · Slow tempo")
        #expect(LiveWorkoutView.cueText("Slow tempo", fromPlan: false) == "Routine · Slow tempo")
    }

    @Test func labelsNumberNormalSetsAndLetterTheRest() {
        let s = sets([.warmup, .normal, .drop, .normal, .failure])
        #expect(s.map { LiveWorkoutView.label(for: $0, in: s) } == ["W", "1", "D", "2", "F"])
    }

    @Test func statsBarVolumeCountsOnlyCompletedWeightedSets() {
        let wex = UUID()
        let done = WorkoutSet(workoutExerciseId: wex, sort: 0, weightKg: 60, reps: 8, completedAt: t0)
        let open = WorkoutSet(workoutExerciseId: wex, sort: 1, weightKg: 60, reps: 8)
        let bodyweight = WorkoutSet(workoutExerciseId: wex, sort: 2, reps: 12, completedAt: t0)
        #expect(WorkoutStatsBar.volumeKg([done, open, bodyweight]) == 480)
    }

    @Test func typeIndexSeparatesWarmupsFromWorkingSets() {
        let s = sets([.warmup, .warmup, .normal, .drop])
        #expect(s.map { LiveWorkoutView.typeIndex(of: $0, in: s) } == [0, 1, 0, 1])
    }

    /// Dumbbell weights are the total of both dumbbells, so their empty weight field says so.
    @Test func dumbbellWeightPlaceholderSaysTotal() {
        let metric = UnitFormatter(system: .metric)
        #expect(SetRowView.weightPlaceholder(aimKg: nil, formatter: metric, dumbbellTotal: true) == "kg total")
        #expect(SetRowView.weightPlaceholder(aimKg: nil, formatter: metric, dumbbellTotal: false) == "kg")
        #expect(SetRowView.weightPlaceholder(aimKg: nil, formatter: UnitFormatter(system: .imperial), dumbbellTotal: true) == "lb total")
        #expect(SetRowView.weightPlaceholder(aimKg: 32, formatter: metric, dumbbellTotal: true) == "32")
    }

    @Test func dumbbellTotalAppliesToDumbbellExercisesOnly() {
        #expect(SetRowView.isDumbbellTotal(equipment: ["dumbbell", "bench"]))
        #expect(!SetRowView.isDumbbellTotal(equipment: ["barbell", "dumbbell"]))
        #expect(!SetRowView.isDumbbellTotal(equipment: ["kettlebell"]))
        #expect(!SetRowView.isDumbbellTotal(equipment: nil))
    }
}
