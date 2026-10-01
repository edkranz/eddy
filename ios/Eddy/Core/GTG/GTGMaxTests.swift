import Foundation
import SwiftData

struct GTGMaxUpdate: Equatable, Sendable {
    let programId: UUID
    let exerciseId: String
    let maxReps: Int
    let suggestedRepsPerSet: Int
    let currentRepsPerSet: Int
}

enum GTGMaxTests {
    /// After a workout finishes: for each exercise with a max-test set, record the best reps
    /// on every non-deleted GTG program for that exercise. reps_per_set is NOT changed.
    @discardableResult
    static func applyWorkoutMaxTests(workoutId: UUID, in context: ModelContext, now: Date = .now) throws -> [GTGMaxUpdate] {
        let wid = workoutId
        var workoutFetch = FetchDescriptor<Workout>(predicate: #Predicate { $0.id == wid })
        workoutFetch.fetchLimit = 1
        guard let workout = try context.fetch(workoutFetch).first,
              workout.deletedAt == nil, workout.endedAt != nil else { return [] }

        let exercises = try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.workoutId == wid && $0.deletedAt == nil }))
        var best: [String: Int] = [:]
        for exercise in exercises {
            let weid = exercise.id
            let sets = try context.fetch(FetchDescriptor<WorkoutSet>(
                predicate: #Predicate { $0.workoutExerciseId == weid && $0.isMaxTest == true && $0.deletedAt == nil }))
            for set in sets {
                guard let reps = set.reps, reps > 0 else { continue }
                best[exercise.exerciseId] = Swift.max(best[exercise.exerciseId] ?? 0, reps)
            }
        }
        guard !best.isEmpty else { return [] }

        let programs = try context.fetch(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.deletedAt == nil }, sortBy: [SortDescriptor(\.createdAt)]))
        var updates: [GTGMaxUpdate] = []
        for program in programs {
            guard let reps = best[program.exerciseId] else { continue }
            program.currentMax = reps
            program.maxTestedAt = now
            program.touch()
            updates.append(GTGMaxUpdate(programId: program.id, exerciseId: program.exerciseId, maxReps: reps,
                                        suggestedRepsPerSet: GTGMath.suggestedRepsPerSet(max: reps),
                                        currentRepsPerSet: program.repsPerSet))
        }
        try context.save()
        return updates
    }

    /// Max test from the GTG screen: logs a one-set finished workout (is_max_test, RIR 0)
    /// so history and the engine see it, and updates the program's max.
    @discardableResult
    static func recordMaxTest(program: GTGProgram, reps: Int, exerciseName: String,
                              in context: ModelContext, now: Date = .now) throws -> GTGMaxUpdate {
        let workout = Workout(name: "Max test: \(exerciseName)", startedAt: now)
        workout.endedAt = now
        context.insert(workout)
        let exercise = WorkoutExercise(workoutId: workout.id, exerciseId: program.exerciseId, sort: 0)
        context.insert(exercise)
        let set = WorkoutSet(workoutExerciseId: exercise.id, sort: 0, type: .failure)
        set.reps = reps
        set.rir = 0
        set.completedAt = now
        set.isMaxTest = true
        context.insert(set)
        workout.touch()
        exercise.touch()
        set.touch()

        program.currentMax = reps
        program.maxTestedAt = now
        program.touch()
        try context.save()
        return GTGMaxUpdate(programId: program.id, exerciseId: program.exerciseId, maxReps: reps,
                            suggestedRepsPerSet: GTGMath.suggestedRepsPerSet(max: reps),
                            currentRepsPerSet: program.repsPerSet)
    }
}
