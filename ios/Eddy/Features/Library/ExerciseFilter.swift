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
    /// (exercise id → times logged) boosted and preferred ones (`preferences`) first within their tier; without text
    /// they are alphabetical. `includeAvoided` (default: yes, the library) keeps the exercises marked "avoid" in the list
    /// so they can be found and changed; a screen where the athlete chooses an exercise for a workout passes false.
    static func apply(_ q: ExerciseQuery, to exercises: [Exercise], history: [String: Int] = [:],
                      preferences: [String: ExercisePreference] = [:], includeAvoided: Bool = true) -> [Exercise] {
        let byId = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return results(q, in: candidates(exercises), history: history, preferences: preferences,
                       includeAvoided: includeAvoided).compactMap { byId[$0] }
    }

    /// What the filters and search read from an exercise, as a value: built once per library change (`candidates`), so
    /// a keystroke reads no model properties (aliases and muscles are decoded on every access) and the ranking can
    /// run off the main actor.
    struct Candidate: Sendable, Equatable {
        let id: String
        let name: String
        let aliases: [String]
        let level: String?
        let category: String
        let equipment: [String]
        let muscleIds: Set<String>

        var search: ExerciseSearch.Candidate { ExerciseSearch.Candidate(id: id, name: name, aliases: aliases, level: level) }
    }

    /// The live exercises as candidates, alphabetical (the order `results` keeps without search text).
    static func candidates(_ exercises: [Exercise]) -> [Candidate] {
        exercises.filter { $0.deletedAt == nil }
            .map { Candidate(id: $0.id, name: $0.name, aliases: $0.aliases, level: $0.level, category: $0.category,
                             equipment: $0.equipment, muscleIds: Set($0.muscles.map(\.muscleId))) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Matching ids: ranked by `ExerciseSearch` with text, else in `candidates`' order. Pure, so callers may run it off
    /// the main actor.
    nonisolated static func results(_ q: ExerciseQuery, in candidates: [Candidate], history: [String: Int] = [:],
                                    preferences: [String: ExercisePreference] = [:], includeAvoided: Bool = true) -> [String] {
        let filtered = candidates.filter { c in
            if !includeAvoided && preferences[c.id] == .avoid { return false }
            if let category = q.category, c.category != category.rawValue { return false }
            if let eq = q.equipment {
                if eq == EquipmentCatalog.bodyweightFilter ? !c.equipment.isEmpty : !c.equipment.contains(eq) { return false }
            }
            if let m = q.muscle, !c.muscleIds.contains(m) { return false }
            return true
        }
        if ExerciseSearch.tokens(q.text).isEmpty { return filtered.map(\.id) }
        // `filtered` already holds the avoided exercises only when the caller wants them (the library).
        return ExerciseSearch.rank(q.text, filtered, history: history, preferences: preferences, includeAvoided: true) { $0.search }
            .map(\.item.id)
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
