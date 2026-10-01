import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct GTGMaxTestsTests {
    @Test func finishedWorkoutMaxTestUpdatesMatchingPrograms() throws {
        let container = try GTGTestSupport.container()
        let context = container.mainContext
        let pull = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        let push = GTGProgram(exerciseId: "pushups", repsPerSet: 8)
        context.insert(pull)
        context.insert(push)
        let workout = Workout(name: "Pull", startedAt: GTGTestSupport.utc("2026-10-02T00:00:00Z"))
        workout.endedAt = GTGTestSupport.utc("2026-10-02T01:00:00Z")
        context.insert(workout)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "pullups", sort: 0)
        context.insert(wex)
        for (i, reps) in [9, 13].enumerated() {
            let set = WorkoutSet(workoutExerciseId: wex.id, sort: i, type: .failure)
            set.reps = reps
            set.isMaxTest = true
            context.insert(set)
        }
        let normal = WorkoutSet(workoutExerciseId: wex.id, sort: 2, type: .normal)
        normal.reps = 20
        context.insert(normal)
        try context.save()

        let now = GTGTestSupport.utc("2026-10-02T01:00:00Z")
        let updates = try GTGMaxTests.applyWorkoutMaxTests(workoutId: workout.id, in: context, now: now)

        #expect(updates == [GTGMaxUpdate(programId: pull.id, exerciseId: "pullups", maxReps: 13,
                                         suggestedRepsPerSet: 7, currentRepsPerSet: 5)])
        #expect(pull.currentMax == 13)
        #expect(pull.maxTestedAt == now)
        #expect(pull.repsPerSet == 5)          // user confirms before reps change
        #expect(pull.needsSync == true)
        #expect(push.currentMax == nil)
    }

    @Test func discardedWorkoutIsIgnored() throws {
        let container = try GTGTestSupport.container()
        let context = container.mainContext
        let pull = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        context.insert(pull)
        let workout = Workout(name: "Pull", startedAt: .now)
        workout.deletedAt = .now
        context.insert(workout)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "pullups", sort: 0)
        context.insert(wex)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, type: .failure)
        set.reps = 15
        set.isMaxTest = true
        context.insert(set)
        try context.save()
        #expect(try GTGMaxTests.applyWorkoutMaxTests(workoutId: workout.id, in: context).isEmpty)
        #expect(pull.currentMax == nil)
    }

    @Test func recordMaxTestLogsAWorkoutSetAndUpdatesTheProgram() throws {
        let container = try GTGTestSupport.container()
        let context = container.mainContext
        let pull = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        context.insert(pull)
        let now = GTGTestSupport.utc("2026-10-02T03:00:00Z")

        let update = try GTGMaxTests.recordMaxTest(program: pull, reps: 11, exerciseName: "Pull-ups", in: context, now: now)

        #expect(update.suggestedRepsPerSet == 6)
        #expect(pull.currentMax == 11)
        #expect(pull.maxTestedAt == now)
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>())
        #expect(sets.count == 1)
        #expect(sets[0].isMaxTest == true)
        #expect(sets[0].reps == 11)
        #expect(sets[0].rir == 0)
        let workouts = try context.fetch(FetchDescriptor<Workout>())
        #expect(workouts.first?.name == "Max test: Pull-ups")
        #expect(workouts.first?.endedAt == now)
    }
}
