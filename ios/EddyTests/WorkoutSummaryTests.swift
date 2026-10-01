import Foundation
import SwiftData
import Testing
@testable import Eddy

struct WorkoutSummaryTests {
    @Test func e1rmUsesRirAndCapsReps() {
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 5, rir: 1) == 120)
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 4, rir: nil) == 120)      // missing RIR counts as 2
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 11, rir: 0) == nil)
        #expect(WorkoutSummary.e1rm(weightKg: nil, reps: 5, rir: 0) == nil)
    }

    @Test func volumeCountsWorkingWeightSetsOnly() {
        let logs = [
            WorkoutSummary.ExerciseLog(exerciseId: "bench", name: "Bench", tracking: .weightReps, sets: [
                SetSnapshot(type: .warmup, weightKg: 40, reps: 10), SetSnapshot(weightKg: 100, reps: 5, rir: 1),
            ]),
            WorkoutSummary.ExerciseLog(exerciseId: "pullups", name: "Pull-up", tracking: .bodyweightReps, sets: [
                SetSnapshot(addedKg: 10, reps: 8),
            ]),
        ]
        let s = WorkoutSummary.make(durationS: 3600, logs: logs, previousBestE1rm: ["bench": 125])
        #expect(s.volumeKg == 500)
        #expect(s.completedSets == 3)
        #expect(s.exerciseCount == 2)
        #expect(s.prs.isEmpty)                                  // 120 < 125

        let pr = WorkoutSummary.make(durationS: 3600, logs: logs, previousBestE1rm: ["bench": 110])
        #expect(pr.prs == [WorkoutSummary.PR(exerciseId: "bench", exerciseName: "Bench", e1rmKg: 120, previousBestKg: 110)])
    }
}
