import Foundation
import SwiftData
@testable import Eddy

/// The only test code that calls M1 model initialisers (plan assumption B4).
/// If M1 initialiser labels differ, adapt this file only; every value is also set via properties below.
@MainActor
enum HistoryFixtures {
    static func container() throws -> ModelContainer {
        try ModelContainer(
            for: Workout.self, WorkoutExercise.self, WorkoutSet.self, Exercise.self, Muscle.self, UserSettings.self,
            BodyMeasurement.self, ProgressPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    static func date(_ iso: String) throws -> Date { try RepoFixtures.isoDate(iso) }

    @discardableResult
    static func exercise(_ id: String, name: String, trackingType: String = "weight_reps", category: String = "strength",
                         bwFactor: Double? = nil, muscles: [(id: String, role: String)] = [],
                         in context: ModelContext) -> Exercise {
        let exercise = Exercise(id: id, name: name, source: "curated")
        exercise.category = category
        exercise.trackingType = trackingType
        exercise.bwFactor = bwFactor
        exercise.muscles = muscles.map { ExerciseMuscle(muscleId: $0.id, role: MuscleRole(rawValue: $0.role) ?? .primary) }
        context.insert(exercise)
        return exercise
    }

    @discardableResult
    static func workout(start: Date, name: String = "Session", ended: Bool = true, in context: ModelContext) -> Workout {
        let workout = Workout(id: UUIDv7.make(), name: name, startedAt: start)
        workout.endedAt = ended ? start.addingTimeInterval(3600) : nil
        context.insert(workout)
        return workout
    }

    @discardableResult
    static func workoutExercise(_ workout: Workout, exerciseId: String, sort: Int = 0, in context: ModelContext) -> WorkoutExercise {
        let wex = WorkoutExercise(id: UUIDv7.make(), workoutId: workout.id, exerciseId: exerciseId, sort: sort)
        context.insert(wex)
        return wex
    }

    @discardableResult
    static func set(_ wex: WorkoutExercise, sort: Int, type: String = "normal", weightKg: Double? = nil,
                    addedKg: Double? = nil, assistKg: Double? = nil, reps: Int? = nil, holdS: Double? = nil,
                    rir: Int? = nil, in context: ModelContext) -> WorkoutSet {
        let set = WorkoutSet(id: UUIDv7.make(), workoutExerciseId: wex.id, sort: sort)
        set.type = type
        set.weightKg = weightKg
        set.addedKg = addedKg
        set.assistKg = assistKg
        set.reps = reps
        set.holdS = holdS
        set.rir = rir
        context.insert(set)
        return set
    }

    @discardableResult
    static func bodyweight(_ kg: Double, at: Date, in context: ModelContext) -> BodyMeasurement {
        let m = BodyMeasurement(id: UUIDv7.make(), kind: "weight", value: kg, unit: "kg", at: at)
        context.insert(m)
        return m
    }
}
