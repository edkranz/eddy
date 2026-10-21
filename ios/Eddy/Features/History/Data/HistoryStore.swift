import Foundation
import SwiftData

/// Read access to M1 workout models for History. This file and HistoryStore+Stats.swift are the only History
/// code that names M1 model properties (plan assumption B4). Not tied to the main actor: it reads whichever context it
/// is given (Today's done-plan PR line reads on a background context).
struct HistoryStore {
    let context: ModelContext

    func finishedWorkouts() throws -> [Workout] {
        try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.endedAt != nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
    }

    func workout(id: UUID) throws -> Workout? {
        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first
    }

    func workoutExercises(workoutId: UUID) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.workoutId == workoutId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }

    func sets(workoutExerciseId: UUID) throws -> [WorkoutSet] {
        try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.workoutExerciseId == workoutExerciseId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }

    func exercise(id: String) throws -> Exercise? {
        try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })).first
    }

    func settings() throws -> UserSettings? {
        try context.fetch(FetchDescriptor<UserSettings>()).first
    }

    func timeZoneId() -> String {
        (try? settings())?.timezone ?? EddyCalendar.defaultTimeZoneId
    }

    func usesImperial() -> Bool {
        (try? settings())?.units == "imperial"
    }

    func bodyweights() throws -> [BodyweightPoint] {
        try Self.bodyweights(in: context)
    }

    /// Off the main actor too (the live workout's PR history loads on a background context).
    static func bodyweights(in context: ModelContext) throws -> [BodyweightPoint] {
        let kind = "weight"
        return try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.kind == kind && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.at)]))
            .map { BodyweightPoint(at: $0.at, kg: $0.value) }
    }

    /// Every live set of `exerciseId` in finished, non-deleted workouts, oldest first. An entry left out of trends
    /// (`excludeFromTrends`) is not here: progress, PRs and the live PR baseline all read this, while the history list,
    /// weekly stats and volume read the entries themselves.
    func progressSets(exerciseId: String) throws -> [ProgressSetInput] {
        try Self.progressSets(exerciseId: exerciseId, in: context)
    }

    /// `progressSets(exerciseId:)` on any context, so the live workout's PR history can load off the main actor.
    static func progressSets(exerciseId: String, in context: ModelContext) throws -> [ProgressSetInput] {
        let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil && !$0.excludeFromTrends }))
        guard !wexes.isEmpty else { return [] }

        let workoutIds = Array(Set(wexes.map(\.workoutId)))
        let workouts = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { workoutIds.contains($0.id) && $0.deletedAt == nil && $0.endedAt != nil }))
        var workoutById: [UUID: Workout] = [:]
        for workout in workouts { workoutById[workout.id] = workout }

        var wexById: [UUID: WorkoutExercise] = [:]
        for wex in wexes { wexById[wex.id] = wex }
        let wexIds = wexes.map(\.id)
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { wexIds.contains($0.workoutExerciseId) && $0.deletedAt == nil }))

        let rows: [(input: ProgressSetInput, wexSort: Int, setSort: Int)] = sets.compactMap { set in
            guard let wex = wexById[set.workoutExerciseId], let workout = workoutById[wex.workoutId] else { return nil }
            let input = ProgressSetInput(
                setId: set.id.uuidString, workoutId: workout.id.uuidString, startedAt: workout.startedAt, type: set.type,
                weightKg: set.weightKg, addedKg: set.addedKg, assistKg: set.assistKg, reps: set.reps, holdS: set.holdS, rir: set.rir)
            return (input, wex.sort, set.sort)
        }
        return rows.sorted { a, b in
            if a.input.startedAt != b.input.startedAt { return a.input.startedAt < b.input.startedAt }
            if a.wexSort != b.wexSort { return a.wexSort < b.wexSort }
            return a.setSort < b.setSort
        }.map(\.input)
    }
}
