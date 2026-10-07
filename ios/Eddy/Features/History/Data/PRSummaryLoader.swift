import Foundation
import SwiftData

struct PRHitRow: Identifiable, Sendable, Equatable {
    let id: String
    let exerciseId: String
    let exerciseName: String
    let label: String
    var kind: AchievementKind = .heaviestWeight
}

enum PRSummaryLoader {
    /// `hits` on a background context (Today's done plan, read each time Today appears): the main actor only waits.
    static func hits(workoutId: UUID, container: ModelContainer) async -> [PRHitRow] {
        await Task.detached(priority: .utility) {
            (try? hits(workoutId: workoutId, store: HistoryStore(context: ModelContext(container)))) ?? []
        }.value
    }

    /// The records `workoutId` set against earlier workouts: History's set records (`PRDetector`), then the workout
    /// totals the live toasts also celebrate (`LivePRDetector.sessionRecords`).
    static func hits(workoutId: UUID, store: HistoryStore) throws -> [PRHitRow] {
        guard let workout = try store.workout(id: workoutId) else { return [] }
        let imperial = store.usesImperial()
        let formatter = UnitFormatter(system: imperial ? .imperial : .metric)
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
                         label: PRFormatter.label($0, trackingType: exercise.trackingType, imperial: imperial),
                         kind: AchievementKind($0.kind))
            }
            let baseline = PRBaseline(trackingType: exercise.trackingType, bwFactor: exercise.bwFactor,
                                      bodyweights: weights, history: history)
            rows += LivePRDetector.sessionRecords(current: current, baseline: baseline).map {
                PRHitRow(id: "\(exercise.id)-\($0.kind.rawValue)", exerciseId: exercise.id, exerciseName: exercise.name,
                         label: AchievementFormatter.recapLabel($0, formatter: formatter), kind: $0.kind)
            }
        }
        return rows
    }

    /// The workout's most significant record (Today's done plan card).
    static func top(_ rows: [PRHitRow]) -> PRHitRow? {
        rows.enumerated().min { a, b in
            a.element.kind == b.element.kind ? a.offset < b.offset : a.element.kind < b.element.kind
        }?.element
    }
}
