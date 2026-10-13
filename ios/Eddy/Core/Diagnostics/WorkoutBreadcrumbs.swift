import Foundation

/// Short names for the live workout's breadcrumbs ("Bench Press set 3"), so each call site stays one line.
extension WorkoutSession {
    func crumbName(_ wex: WorkoutExercise) -> String {
        exercise(for: wex)?.name ?? wex.exerciseId
    }

    func crumbName(_ set: WorkoutSet) -> String {
        guard let wex = exercises.first(where: { $0.id == set.workoutExerciseId }) else { return "set" }
        let index = (sets(for: wex).firstIndex { $0.id == set.id } ?? 0) + 1
        return "\(crumbName(wex)) set \(index)"
    }
}
