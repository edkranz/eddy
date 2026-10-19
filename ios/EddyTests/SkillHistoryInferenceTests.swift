import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Spec §13 K4: a new skill goal starts where the workout history already is (the backend's inferStartStepId).
@MainActor
@Suite struct SkillHistoryInferenceTests {
    let reps = SkillCriterion(type: .reps, sets: 3, target: 8)

    func step(_ id: String, _ sort: Int, _ exercise: String, requires: [String], criterion: SkillCriterion? = nil) -> SkillInferenceStep {
        SkillInferenceStep(id: id, sort: sort, exerciseId: exercise, criterion: criterion ?? reps, requires: requires)
    }
    var ladder: [SkillInferenceStep] {
        [step("s1", 1, "ex1", requires: []), step("s2", 2, "ex2", requires: ["s1"]),
         step("s3", 3, "ex3", requires: ["s2"]), step("s4", 4, "ex4", requires: ["s3"])]
    }
    func did(_ exercise: String, _ values: [Int], workout: String = UUID().uuidString, side: String? = nil) -> [SkillHistorySet] {
        values.map { SkillHistorySet(workoutId: workout, exerciseId: exercise, type: "normal", side: side, reps: $0) }
    }

    @Test func startsAtTheFirstStepWithoutHistoryAndPastTheFurthestStepMetOnce() {
        #expect(SkillHistoryInference.startStepId(steps: ladder, sets: [], bodyweightKg: 80) == "s1")
        #expect(SkillHistoryInference.startStepId(steps: ladder, sets: did("ex2", [8, 8, 8]), bodyweightKg: 80) == "s3")
        #expect(SkillHistoryInference.startStepId(steps: ladder, sets: did("ex2", [8, 8, 6]), bodyweightKg: 80) == "s1")
        #expect(SkillHistoryInference.startStepId(steps: ladder, sets: did("ex4", [9, 9, 9]) + did("ex1", [8, 8, 8]),
                                                  bodyweightKg: 80) == "s4")
    }

    @Test func countsAlternatesAndPerSideAndIgnoresMeasurementSteps() {
        var alt = reps
        alt.altExerciseIds = ["alt"]
        alt.perSide = true
        let steps = [step("a", 1, "ex-a", requires: [], criterion: alt), step("b", 2, "ex-b", requires: ["a"]),
                     step("c", 3, "ex-c", requires: ["a"])]
        // A set without a side counts for both sides.
        #expect(SkillHistoryInference.startStepId(steps: steps, sets: did("alt", [8, 8, 8]), bodyweightKg: 80) == "b")
        // Only the left side reached the target: not met.
        let left = did("alt", [8, 8, 8], workout: "w", side: "left") + did("alt", [5, 5, 5], workout: "w", side: "right")
        #expect(SkillHistoryInference.startStepId(steps: steps, sets: left, bodyweightKg: 80) == "a")
        let flex = [step("m", 1, "ex-m", requires: [],
                         criterion: SkillCriterion(type: .measurement, target: 0, metric: "hip_to_floor", unit: "cm", comparator: "lte"))]
        #expect(SkillHistoryInference.startStepId(steps: flex, sets: did("ex-m", [30, 30, 30]), bodyweightKg: 80) == "m")
    }

    @Test func addGoalStartsPastWhatTheHistoryShows() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let squat = SkillCriterion(type: .reps, sets: 3, target: 8, perSide: true, altExerciseIds: ["dumbbell-bulgarian-split-squat"])
        context.insert(try SkillTestSupport.step("p-split", skill: "p", sort: 1, exercise: "bodyweight-split-squat", requires: [], criterion: reps))
        context.insert(try SkillTestSupport.step("p-bulgarian", skill: "p", sort: 2, exercise: "bulgarian-split-squat", requires: ["p-split"], criterion: squat))
        let box = SkillCriterion(type: .reps, sets: 3, target: 8, perSide: true)   // no alternates: the dumbbell sets don't count here
        context.insert(try SkillTestSupport.step("p-box", skill: "p", sort: 3, exercise: "box-pistol-squat", requires: ["p-bulgarian"], criterion: box))
        let workout = Workout(name: "Legs", startedAt: Date(timeIntervalSince1970: 1_789_000_000), endedAt: Date(timeIntervalSince1970: 1_789_003_600))
        context.insert(workout)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "dumbbell-bulgarian-split-squat", sort: 0)
        context.insert(wex)
        for i in 0..<3 { context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, weightKg: 12, reps: 8)) }
        try context.save()
        let start = try SkillGoalActions.addGoal(skillId: "p", context: context, now: Date(timeIntervalSince1970: 1_790_000_000))
        #expect(start.goal.currentStepId == "p-box")
        #expect(start.inferredFrom?.stepId == "p-bulgarian")
    }
}
