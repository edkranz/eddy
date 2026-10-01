import Foundation

struct PRHitRow: Identifiable, Sendable, Equatable {
    let id: String
    let exerciseId: String
    let exerciseName: String
    let label: String
}

@MainActor
enum PRSummaryLoader {
    static func hits(workoutId: UUID, store: HistoryStore) throws -> [PRHitRow] {
        guard let workout = try store.workout(id: workoutId) else { return [] }
        let imperial = store.usesImperial()
        let timeZoneId = store.timeZoneId()
        let weights = try store.bodyweights()
        var seen = Set<String>()
        var rows: [PRHitRow] = []
        for wex in try store.workoutExercises(workoutId: workoutId) where seen.insert(wex.exerciseId).inserted {
            guard let exercise = try store.exercise(id: wex.exerciseId) else { continue }
            let all = try store.progressSets(exerciseId: wex.exerciseId)
            let current = all.filter { $0.workoutId == workout.id.uuidString }
            let history = all.filter { $0.startedAt < workout.startedAt }
            let records = PRDetector.detect(trackingType: exercise.trackingType, bwFactor: exercise.bwFactor,
                                            timeZoneId: timeZoneId, bodyweights: weights,
                                            history: history, current: current)
            rows += records.map {
                PRHitRow(id: "\(exercise.id)-\($0.id)", exerciseId: exercise.id, exerciseName: exercise.name,
                         label: PRFormatter.label($0, trackingType: exercise.trackingType, imperial: imperial))
            }
        }
        return rows
    }
}
