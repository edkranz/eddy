import Foundation
import SwiftData

extension Notification.Name {
    /// Posted by the live-workout finish flow after the finished workout is saved. `userInfo["workout_id"]` is its UUID.
    static let eddyWorkoutFinished = Notification.Name("au.eddy.workoutFinished")
}

struct WorkoutExportCandidate: Sendable, Equatable {
    var id: UUID
    var source: String
    var startedAt: Date
    var endedAt: Date?
    var deleted: Bool
    /// Exercise category of each working (non-warm-up) set.
    var workingSetCategories: [String]
}

/// Writes finished Eddy workouts to Apple Health once each. Only `source == "app"` workouts that end after the
/// moment Health was connected are written, so connecting never back-fills Hevy imports or old history.
@MainActor
final class WorkoutHealthExporter {
    typealias CandidateProvider = @MainActor () throws -> [WorkoutExportCandidate]

    private let service: any HealthService
    private let defaults: UserDefaults
    private let candidates: CandidateProvider

    init(service: any HealthService, context: ModelContext, defaults: UserDefaults, candidates: CandidateProvider? = nil) {
        self.service = service
        self.defaults = defaults
        self.candidates = candidates ?? {
            try WorkoutHealthExporter.candidates(in: context, since: WorkoutHealthExporter.exportSince(defaults))
        }
    }

    static func exportSince(_ defaults: UserDefaults) -> Date? {
        (defaults.object(forKey: HealthDefaults.exportSince) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    /// Majority of working sets: stretch+mobility → flexibility; calisthenics → functional strength; else traditional.
    static func classify(_ categories: [String]) -> EddyWorkoutKind {
        guard !categories.isEmpty else { return .traditionalStrength }
        let total = Double(categories.count)
        let flexibility = Double(categories.filter { $0 == "stretch" || $0 == "mobility" }.count)
        let calisthenics = Double(categories.filter { $0 == "calisthenics" }.count)
        if flexibility / total > 0.5 { return .flexibility }
        if calisthenics / total > 0.5 { return .functionalStrength }
        return .traditionalStrength
    }

    static func pending(_ list: [WorkoutExportCandidate], exported: Set<String>, since: Date?) -> [HealthWorkoutToSave] {
        guard let since else { return [] }
        return list.compactMap { w in
            guard w.source == "app", !w.deleted, let end = w.endedAt, end >= since, end > w.startedAt,
                  !exported.contains(w.id.uuidString.lowercased())
            else { return nil }
            return HealthWorkoutToSave(eddyWorkoutId: w.id, kind: classify(w.workingSetCategories), start: w.startedAt, end: end)
        }
    }

    static func candidates(in context: ModelContext, since: Date?) throws -> [WorkoutExportCandidate] {
        guard let since else { return [] }
        let cutoff = since.addingTimeInterval(-86_400)
        let workouts = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.source == "app" && $0.deletedAt == nil && $0.startedAt >= cutoff }
        ))
        return try workouts.map { workout in
            let workoutId = workout.id
            let items = try context.fetch(FetchDescriptor<WorkoutExercise>(
                predicate: #Predicate { $0.workoutId == workoutId && $0.deletedAt == nil }
            ))
            var categories: [String] = []
            for item in items {
                let exerciseId = item.exerciseId
                let itemId = item.id
                let category = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == exerciseId })).first?.category ?? "strength"
                let working = try context.fetchCount(FetchDescriptor<WorkoutSet>(
                    predicate: #Predicate { $0.workoutExerciseId == itemId && $0.deletedAt == nil && $0.type != "warmup" }
                ))
                categories += Array(repeating: category, count: working)
            }
            return WorkoutExportCandidate(
                id: workout.id, source: workout.source, startedAt: workout.startedAt, endedAt: workout.endedAt,
                deleted: workout.deletedAt != nil, workingSetCategories: categories
            )
        }
    }

    /// Returns how many workouts were written. Stops at the first failure (usually: write access denied).
    func exportPending() async -> Int {
        var exported = Set(defaults.stringArray(forKey: HealthDefaults.exportedWorkoutIds) ?? [])
        guard let list = try? Self.pending(candidates(), exported: exported, since: Self.exportSince(defaults)) else { return 0 }
        var written = 0
        for item in list {
            do {
                try await service.save(item)
            } catch {
                break
            }
            exported.insert(item.eddyWorkoutId.uuidString.lowercased())
            written += 1
        }
        if written > 0 { defaults.set(Array(exported), forKey: HealthDefaults.exportedWorkoutIds) }
        return written
    }
}
