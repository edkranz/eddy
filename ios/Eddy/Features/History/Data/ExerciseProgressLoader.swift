import Foundation

enum ProgressMetric: String, CaseIterable, Identifiable, Sendable {
    case e1rm, bestSet, volume

    var id: String { rawValue }

    var title: String {
        switch self {
        case .e1rm: return "e1RM"
        case .bestSet: return "Best set"
        case .volume: return "Volume"
        }
    }
}

struct ExerciseProgressState: Sendable, Equatable {
    let exerciseId: String
    let exerciseName: String
    let trackingType: String
    let imperial: Bool
    let result: ProgressResult
    let needsBodyweight: Bool

    var metrics: [ProgressMetric] {
        if TrackingTypes.isHold(trackingType) || needsBodyweight { return [.bestSet] }
        return ProgressMetric.allCases
    }
}

@MainActor
enum ExerciseProgressLoader {
    static func load(exerciseId: String, store: HistoryStore) throws -> ExerciseProgressState? {
        guard let exercise = try store.exercise(id: exerciseId) else { return nil }
        let weights = try store.bodyweights()
        let result = ProgressCalculator.compute(ProgressInput(
            trackingType: exercise.trackingType, bwFactor: exercise.bwFactor, timeZoneId: store.timeZoneId(),
            bodyweights: weights, sets: try store.progressSets(exerciseId: exerciseId)))
        let needsBodyweight = exercise.trackingType == TrackingTypes.bodyweightReps && exercise.bwFactor != nil && weights.isEmpty
        return ExerciseProgressState(exerciseId: exercise.id, exerciseName: exercise.name, trackingType: exercise.trackingType,
                                     imperial: store.usesImperial(), result: result, needsBodyweight: needsBodyweight)
    }
}
