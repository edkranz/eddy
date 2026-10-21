import Foundation
import SwiftData

/// What the finish screen shows.
struct WorkoutSummary: Equatable, Sendable {
    struct PR: Equatable, Sendable {
        var exerciseId: String
        var exerciseName: String
        var e1rmKg: Double
        var previousBestKg: Double?
    }

    var durationS: TimeInterval
    var exerciseCount: Int
    var completedSets: Int
    /// Σ weight × reps over completed non-warm-up weight_reps sets.
    var volumeKg: Double
    var prs: [PR]

    /// Epley with RIR: load × (1 + (reps + RIR)/30); reps ≤ 10 only; missing RIR counts as 2 (engine rule).
    static func e1rm(weightKg: Double?, reps: Int?, rir: Int?) -> Double? {
        guard let w = weightKg, w > 0, let r = reps, r > 0, r <= 10 else { return nil }
        return w * (1 + Double(r + (rir ?? 2)) / 30)
    }

    struct ExerciseLog: Sendable {
        var exerciseId: String
        var name: String
        var tracking: TrackingType
        var sets: [SetSnapshot]
    }

    static func make(durationS: TimeInterval, logs: [ExerciseLog], previousBestE1rm: [String: Double]) -> WorkoutSummary {
        var volume = 0.0
        var completed = 0
        var prs: [PR] = []
        for log in logs {
            completed += log.sets.count
            let working = log.sets.filter { $0.type != .warmup }
            if log.tracking == .weightReps {
                volume += working.reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
                let best = working.compactMap { e1rm(weightKg: $0.weightKg, reps: $0.reps, rir: $0.rir) }.max()
                if let best {
                    let prev = previousBestE1rm[log.exerciseId]
                    if prev == nil || best > prev! + 0.0001 {
                        prs.append(PR(exerciseId: log.exerciseId, exerciseName: log.name,
                                      e1rmKg: (best * 10).rounded() / 10, previousBestKg: prev))
                    }
                }
            }
        }
        return WorkoutSummary(durationS: durationS, exerciseCount: logs.filter { !$0.sets.isEmpty }.count,
                              completedSets: completed, volumeKg: volume, prs: prs)
    }

    /// Best historical e1RM per exercise from finished workouts other than `excluding`. An entry left out of trends
    /// doesn't count.
    @MainActor
    static func previousBest(exerciseIds: Set<String>, excluding workoutId: UUID, in context: ModelContext) throws -> [String: Double] {
        var out: [String: Double] = [:]
        let finished = Dictionary(try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil })).map { ($0.id, $0.isImported) },
            uniquingKeysWith: { a, _ in a })
        for exerciseId in exerciseIds {
            let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
                predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil && !$0.excludeFromTrends }))
            for e in wexes where e.workoutId != workoutId {
                guard let imported = finished[e.workoutId] else { continue }
                for s in try WorkoutSet.forExercise(e.id, in: context) where (s.isCompleted || imported) && s.setType != .warmup {
                    if let v = e1rm(weightKg: s.weightKg, reps: s.reps, rir: s.rir) {
                        out[exerciseId] = max(out[exerciseId] ?? 0, v)
                    }
                }
            }
        }
        return out
    }
}
