import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct PreviousPerformanceTests {
    @Test func findsMostRecentFinishedWorkoutExcludingLive() throws {
        let context = try makeContext()
        func log(_ name: String, at start: Date, ended: Bool, weights: [Double]) -> Workout {
            let w = Workout(name: name, startedAt: start, endedAt: ended ? start.addingTimeInterval(3600) : nil)
            let e = WorkoutExercise(workoutId: w.id, exerciseId: "bench", sort: 0)
            context.insert(w); context.insert(e)
            for (i, kg) in weights.enumerated() {
                context.insert(WorkoutSet(workoutExerciseId: e.id, sort: i, weightKg: kg, reps: 8, completedAt: start))
            }
            return w
        }
        _ = log("old", at: t0, ended: true, weights: [50])
        _ = log("recent", at: t0.addingTimeInterval(86_400), ended: true, weights: [60, 62.5])
        let live = log("live", at: t0.addingTimeInterval(2 * 86_400), ended: false, weights: [70])
        try context.save()

        let prev = try PreviousPerformance.lastSets(exerciseId: "bench", excludingWorkoutId: live.id, in: context)
        #expect(prev.map(\.weightKg) == [60, 62.5])
        #expect(try PreviousPerformance.lastSets(exerciseId: "squat", excludingWorkoutId: nil, in: context).isEmpty)
    }

    /// Hevy-imported sets arrive with completed_at = NULL (the CSV has no per-set tick time), and
    /// unticked sets never survive finish() in the app, so every set of an imported workout counts.
    @Test func hevyImportedSetsWithoutCompletedAtCount() throws {
        let context = try makeContext()
        let w = Workout(name: "Push Day", startedAt: t0, endedAt: t0.addingTimeInterval(3600), source: "hevy_import")
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "bench", sort: 0)
        context.insert(w); context.insert(e)
        context.insert(WorkoutSet(workoutExerciseId: e.id, sort: 0, weightKg: 100, reps: 6, rir: 2))
        context.insert(WorkoutSet(workoutExerciseId: e.id, sort: 1, weightKg: 102.5, reps: 5, rir: 1))
        try context.save()

        let prev = try PreviousPerformance.lastSets(exerciseId: "bench", excludingWorkoutId: nil, in: context)
        #expect(prev.map(\.weightKg) == [100, 102.5])
        let best = try WorkoutSummary.previousBest(exerciseIds: ["bench"], excluding: UUID(), in: context)
        #expect(best["bench"] != nil)
    }

    @Test func matchesWarmupsAndWorkingSetsSeparately() {
        let prev = [SetSnapshot(type: .warmup, weightKg: 20), SetSnapshot(type: .normal, weightKg: 60),
                    SetSnapshot(type: .failure, weightKg: 62.5)]
        #expect(PreviousPerformance.match(previous: prev, type: .warmup, index: 0)?.weightKg == 20)
        #expect(PreviousPerformance.match(previous: prev, type: .normal, index: 0)?.weightKg == 60)
        #expect(PreviousPerformance.match(previous: prev, type: .drop, index: 1)?.weightKg == 62.5)
        #expect(PreviousPerformance.match(previous: prev, type: .normal, index: 2) == nil)
    }

    @Test func describesEveryTrackingType() {
        let kg = UnitFormatter(system: .metric)
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 60, reps: 8, rir: 2), tracking: .weightReps, formatter: kg) == "60 kg × 8 @2")
        #expect(PreviousPerformance.describe(SetSnapshot(addedKg: 10, reps: 5), tracking: .bodyweightReps, formatter: kg) == "+10 kg × 5")
        #expect(PreviousPerformance.describe(SetSnapshot(assistKg: 16, reps: 6, rir: 5), tracking: .bodyweightReps, formatter: kg) == "−16 kg × 6 @5+")
        #expect(PreviousPerformance.describe(SetSnapshot(reps: 12), tracking: .bodyweightReps, formatter: kg) == "BW × 12")
        #expect(PreviousPerformance.describe(SetSnapshot(side: .left, holdS: 45), tracking: .holdPerSide, formatter: kg) == "L 45s")
        #expect(PreviousPerformance.describe(SetSnapshot(durationS: 1500, distanceM: 5000), tracking: .distanceDuration, formatter: kg) == "5.00 km · 25:00")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 100, reps: 5), tracking: .weightReps,
                                             formatter: UnitFormatter(system: .imperial)) == "220.5 lb × 5")
    }
}
