import Foundation

struct WorkoutDetail: Sendable, Equatable {
    struct Line: Identifiable, Sendable, Equatable {
        let id: UUID
        let text: String
    }
    struct Block: Identifiable, Sendable, Equatable {
        let id: UUID
        let exerciseId: String
        let exerciseName: String
        let trackingType: String
        let notes: String?
        /// Left out of progress, PRs and targets (still listed here and counted in volume).
        var excludeFromTrends = false
        let lines: [Line]
    }
    let id: UUID
    let name: String
    let startedAt: Date
    let endedAt: Date?
    let notes: String?
    let blocks: [Block]
}

extension SetSummary {
    init(_ set: WorkoutSet) {
        self.init(type: set.type, side: set.side, weightKg: set.weightKg, addedKg: set.addedKg, assistKg: set.assistKg,
                  reps: set.reps, holdS: set.holdS, durationS: set.durationS, distanceM: set.distanceM, rir: set.rir)
    }
}

@MainActor
enum WorkoutDetailLoader {
    static func load(workoutId: UUID, store: HistoryStore) throws -> WorkoutDetail? {
        guard let workout = try store.workout(id: workoutId), workout.deletedAt == nil else { return nil }
        let imperial = store.usesImperial()
        let blocks = try store.workoutExercises(workoutId: workoutId).map { wex in
            let exercise = try store.exercise(id: wex.exerciseId)
            let trackingType = exercise?.trackingType ?? TrackingTypes.weightReps
            let lines = try store.sets(workoutExerciseId: wex.id).map { set in
                WorkoutDetail.Line(id: set.id, text: SetFormatter.describe(SetSummary(set), trackingType: trackingType, imperial: imperial))
            }
            return WorkoutDetail.Block(id: wex.id, exerciseId: wex.exerciseId, exerciseName: exercise?.name ?? wex.exerciseId,
                                       trackingType: trackingType, notes: wex.notes,
                                       excludeFromTrends: wex.excludeFromTrends, lines: lines)
        }
        return WorkoutDetail(id: workout.id, name: workout.name, startedAt: workout.startedAt, endedAt: workout.endedAt,
                             notes: workout.notes, blocks: blocks)
    }
}
