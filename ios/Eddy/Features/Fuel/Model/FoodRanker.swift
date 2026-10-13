import Foundation

/// Swift port of the base scoring in backend/src/foods/rank.ts (tokens, first word, source, length) – keep the two in sync.
/// The server also applies synonyms ("cooked" → boiled), partial matches and confidence; this offline ranker does not yet.
enum FoodRanker {
    private static let sourceWeight: [String: Double] = ["custom": 3, "afcd": 2, "off": 1, "usda": 0]

    private static func words(_ s: String) -> [String] {
        FoodText.fold(s).split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
    }

    static func tokenize(_ query: String) -> [String] {
        Array(words(query).filter { $0.count >= 2 }.prefix(6)).map(stem)
    }

    /// Plural → stem that prefix-matches the singular: eggs→egg, tomatoes→tomato, berries→berr. Mirrors rank.ts.
    static func stem(_ t: String) -> String {
        guard t.count > 3 else { return t }
        if t.hasSuffix("ies") { return String(t.dropLast(3)) }
        if t.hasSuffix("oes") { return String(t.dropLast(2)) }
        if t.hasSuffix("es") && !t.hasSuffix("ses") { return String(t.dropLast(2)) }
        if t.hasSuffix("s") && !t.hasSuffix("ss") { return String(t.dropLast(1)) }
        return t
    }

    static func score(tokens: [String], item: FoodItem) -> Double? {
        let hay = FoodText.searchKey(name: item.name, brand: item.brand)
        let ws = words(hay)
        var score = 0.0
        for t in tokens {
            if ws.contains(t) { score += 10 }
            else if ws.contains(where: { $0.hasPrefix(t) }) { score += 6 }
            else if hay.contains(t) { score += 2 }
            else { return nil }
        }
        if let first = ws.first, let t0 = tokens.first, first.hasPrefix(t0) { score += 5 }
        score += sourceWeight[item.source] ?? 0
        score -= Double(min(ws.count, 20)) * 0.2
        return score
    }

    static func rank(_ query: String, _ items: [FoodItem], limit: Int = 25) -> [FoodItem] {
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return [] }
        var seen = Set<String>()
        var scored: [(FoodItem, Double)] = []
        for item in items where seen.insert(item.id).inserted {
            if let s = score(tokens: tokens, item: item) { scored.append((item, s)) }
        }
        scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
        return scored.prefix(limit).map(\.0)
    }
}
