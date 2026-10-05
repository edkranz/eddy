import Foundation
import SwiftData

/// Library search state.
struct ExerciseQuery: Equatable, Sendable {
    var text = ""
    var muscle: String?
    var equipment: String?
    var category: ExerciseCategory?
}

enum ExerciseFilter {
    /// Muscle matches primary or secondary; deleted rows are hidden. With text, results are ranked by
    /// `ExerciseSearch` (the same algorithm as the server's `search_exercises`), with exercises from `history`
    /// (exercise id → times logged) boosted; without text they are alphabetical.
    static func apply(_ q: ExerciseQuery, to exercises: [Exercise], history: [String: Int] = [:]) -> [Exercise] {
        let filtered = exercises
            .filter { $0.deletedAt == nil }
            .filter { e in
                if let c = q.category, e.category != c.rawValue { return false }
                if let eq = q.equipment {
                    if eq == EquipmentCatalog.bodyweightFilter ? !e.equipment.isEmpty : !e.equipment.contains(eq) { return false }
                }
                if let m = q.muscle, !e.muscles.contains(where: { $0.muscleId == m }) { return false }
                return true
            }
        if ExerciseSearch.tokens(q.text).isEmpty {
            return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return ExerciseSearch.rank(q.text, filtered, history: history) {
            ExerciseSearch.Candidate(id: $0.id, name: $0.name, aliases: $0.aliases, level: $0.level)
        }.map(\.item)
    }

    /// exercise id → number of live workout entries, for boosting the user's own exercises in search.
    static func historyCounts(in context: ModelContext) -> [String: Int] {
        var descriptor = FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.deletedAt == nil })
        descriptor.propertiesToFetch = [\.exerciseId]
        let rows = (try? context.fetch(descriptor)) ?? []
        return rows.reduce(into: [:]) { $0[$1.exerciseId, default: 0] += 1 }
    }

    static func normalize(_ s: String) -> String { ExerciseSearch.normalize(s) }
}
