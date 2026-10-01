import Foundation
import SwiftData

extension HistoryStore {
    /// Sets, exercise info and workout starts for the week containing `date` (M1-coupled reads, assumption B4).
    func statInputs(weekOf date: Date, calendar: Calendar) throws
        -> (sets: [StatSet], exercises: [String: StatExercise], workoutStarts: [Date]) {
        let start = EddyCalendar.weekStart(of: date, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        let workouts = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate {
            $0.deletedAt == nil && $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end
        }))
        guard !workouts.isEmpty else { return ([], [:], []) }

        var startById: [UUID: Date] = [:]
        for workout in workouts { startById[workout.id] = workout.startedAt }
        let workoutIds = workouts.map(\.id)
        let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate {
            workoutIds.contains($0.workoutId) && $0.deletedAt == nil
        }))
        var wexById: [UUID: WorkoutExercise] = [:]
        for wex in wexes { wexById[wex.id] = wex }
        let wexIds = wexes.map(\.id)
        let rawSets = try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate {
            wexIds.contains($0.workoutExerciseId) && $0.deletedAt == nil
        }))
        let sets: [StatSet] = rawSets.compactMap { set in
            guard let wex = wexById[set.workoutExerciseId], let at = startById[wex.workoutId] else { return nil }
            return StatSet(exerciseId: wex.exerciseId, at: at, type: set.type, rir: set.rir)
        }

        let exerciseIds = Array(Set(wexes.map(\.exerciseId)))
        let rows = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { exerciseIds.contains($0.id) }))
        var exercises: [String: StatExercise] = [:]
        for row in rows {
            exercises[row.id] = StatExercise(category: row.category,
                                             muscles: row.muscles.map { MuscleShare(muscleId: $0.muscleId, role: $0.role.rawValue) })
        }
        return (sets, exercises, workouts.map(\.startedAt))
    }
}
