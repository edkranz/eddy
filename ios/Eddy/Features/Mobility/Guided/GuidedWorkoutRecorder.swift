import Foundation
import SwiftData

@MainActor
protocol GuidedWorkoutSink: AnyObject {
    var hasLoggedSets: Bool { get }
    func record(_ hold: LoggedHold)
    func finish(endedAt: Date) throws -> Workout?
    func discard()
}

/// Writes guided holds into a local Workout as they happen. Rows are saved immediately, so they survive a crash
/// (the next launch reopens the unfinished workout like any live workout), but they keep `needsSync = false` until
/// `finish`, per spec §6: an in-progress workout is local only (`LiveWorkoutHoldback` also holds it back).
@MainActor
final class SwiftDataGuidedRecorder: GuidedWorkoutSink {
    private let context: ModelContext
    private let name: String
    private let routineId: UUID?
    private let plannedWorkoutId: UUID?
    private let startedAt: Date
    private(set) var workout: Workout?
    private var exercisesByItem: [Int: WorkoutExercise] = [:]
    private var setsByStep: [Int: WorkoutSet] = [:]
    private var nextSetSort: [Int: Int] = [:]

    init(context: ModelContext, name: String, routineId: UUID?, plannedWorkoutId: UUID?, startedAt: Date) {
        self.context = context
        self.name = name
        self.routineId = routineId
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
    }

    var hasLoggedSets: Bool { !setsByStep.isEmpty }

    func record(_ hold: LoggedHold) {
        let workout = ensureWorkout()
        let exercise = ensureExercise(itemIndex: hold.itemIndex, exerciseId: hold.exerciseId, workoutId: workout.id)
        let set: WorkoutSet
        if let existing = setsByStep[hold.stepIndex] {
            set = existing
        } else {
            let sort = nextSetSort[hold.itemIndex, default: 0]
            nextSetSort[hold.itemIndex] = sort + 1
            set = WorkoutSet(workoutExerciseId: exercise.id, sort: sort, type: .normal)
            set.needsSync = false
            context.insert(set)
            setsByStep[hold.stepIndex] = set
        }
        set.side = hold.side?.rawValue
        set.holdS = hold.holdS
        set.durationS = hold.durationS
        set.reps = hold.reps
        set.completedAt = hold.completedAt
        try? context.save()
    }

    func finish(endedAt: Date) throws -> Workout? {
        guard let workout, hasLoggedSets else {
            discard()
            return nil
        }
        workout.endedAt = endedAt
        workout.touch()
        for exercise in exercisesByItem.values { exercise.touch() }
        for set in setsByStep.values { set.touch() }
        try context.save()
        return workout
    }

    /// Like `WorkoutSession.discard`: the rows never reached the server, so they are deleted outright.
    func discard() {
        for set in setsByStep.values { context.delete(set) }
        for exercise in exercisesByItem.values { context.delete(exercise) }
        if let workout { context.delete(workout) }
        try? context.save()
        workout = nil
        exercisesByItem = [:]
        setsByStep = [:]
        nextSetSort = [:]
    }

    private func ensureWorkout() -> Workout {
        if let workout { return workout }
        let created = Workout(name: name, startedAt: startedAt)
        created.routineId = routineId
        created.plannedWorkoutId = plannedWorkoutId
        created.source = "app"
        created.needsSync = false
        context.insert(created)
        workout = created
        return created
    }

    private func ensureExercise(itemIndex: Int, exerciseId: String, workoutId: UUID) -> WorkoutExercise {
        if let existing = exercisesByItem[itemIndex] { return existing }
        let created = WorkoutExercise(workoutId: workoutId, exerciseId: exerciseId, sort: exercisesByItem.count)
        created.needsSync = false
        context.insert(created)
        exercisesByItem[itemIndex] = created
        return created
    }
}
