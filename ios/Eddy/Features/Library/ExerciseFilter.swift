import Foundation

/// Library search state.
struct ExerciseQuery: Equatable, Sendable {
    var text = ""
    var muscle: String?
    var equipment: String?
    var category: ExerciseCategory?
}

enum ExerciseFilter {
    /// Every whitespace-separated token must appear in the name or an alias (case- and
    /// diacritic-insensitive). Muscle matches primary or secondary. Deleted rows are hidden.
    /// Results: names starting with the query first, then alphabetical.
    static func apply(_ q: ExerciseQuery, to exercises: [Exercise]) -> [Exercise] {
        let tokens = normalize(q.text).split(separator: " ").map(String.init)
        let needle = normalize(q.text)
        return exercises
            .filter { $0.deletedAt == nil }
            .filter { e in
                if let c = q.category, e.category != c.rawValue { return false }
                if let eq = q.equipment {
                    if eq == EquipmentCatalog.bodyweightFilter ? !e.equipment.isEmpty : !e.equipment.contains(eq) { return false }
                }
                if let m = q.muscle, !e.muscles.contains(where: { $0.muscleId == m }) { return false }
                guard !tokens.isEmpty else { return true }
                let haystack = ([e.name] + e.aliases).map(normalize).joined(separator: " | ")
                return tokens.allSatisfy { haystack.contains($0) }
            }
            .sorted { a, b in
                let ap = !needle.isEmpty && normalize(a.name).hasPrefix(needle)
                let bp = !needle.isEmpty && normalize(b.name).hasPrefix(needle)
                if ap != bp { return ap }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .init(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
