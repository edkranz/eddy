import Foundation

/// Swift port of backend/src/foods/rank.ts and plausibility.ts's category ranges – keep the two in sync. Offline search
/// matches like the server: synonyms ("cooked" → boiled), opposites ("raw" never matches "cooked"), a missing word
/// on longer queries, a penalty for packaged dishes, and a confidence per match.
enum FoodRanker {
    private static let sourceWeight: [String: Double] = ["custom": 3, "afcd": 2, "off": 1, "usda": 0]

    /// Query token → words AFCD uses instead (rank.ts SYNONYMS). The first is the usual meaning and scores higher.
    static let synonyms: [String: [String]] = [
        "cooked": ["boiled", "steamed", "poached", "microwaved", "baked", "roasted", "grilled", "fried", "scrambled",
                   "casseroled", "stewed", "simmered", "braised"],
        "raw": ["uncooked"],
        "uncooked": ["raw", "dry"],
        "jasmine": ["white"],
        "basmati": ["white"],
        "yogurt": ["yoghurt"],
        "shrimp": ["prawn"],
        "ground": ["mince"],
    ]

    /// A name with one of these words is the opposite of what was asked for, as is "un" + the token.
    private static let opposites: [String: [String]] = [
        "cooked": ["raw", "dry"],
        "raw": ["cooked"] + (synonyms["cooked"] ?? []),
    ]

    /// Name words that make a packaged product a dish rather than a single food, unless the query uses them too.
    private static let compositeWords: Set<String> = ["kit", "meal", "with", "and", "sauce", "dish", "bowl", "salad",
                                                      "soup", "curry", "stir", "sandwich", "wrap", "pizza", "pie", "burger"]
    private static let compositeExtraWords = 8

    private static func words(_ s: String) -> [String] {
        FoodText.fold(s).split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
    }

    private static func queryWords(_ query: String) -> [String] {
        Array(words(query).filter { $0.count >= 2 }.prefix(6))
    }

    static func tokenize(_ query: String) -> [String] {
        queryWords(query).map(stem)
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

    /// Query words a food may lack and still be offered: none for 1–2 words, then fewer than half.
    static func maxMissing(_ tokenCount: Int) -> Int { (tokenCount - 1) / 2 }

    /// Every word a catalog row could match a token by: the token and its synonyms (FoodCatalog's candidate fetch).
    static func candidateWords(_ tokens: [String]) -> [String] {
        var out: [String] = []
        for t in tokens + tokens.flatMap({ synonyms[$0] ?? [] }) where !out.contains(t) { out.append(t) }
        return out
    }

    /// Points for one query token: whole word 10, synonym 9 or 8, word prefix 6, substring 2, missing 0, opposite -1.
    private static func tokenScore(_ t: String, words ws: [String], hay: String) -> Int {
        if ws.contains("un\(t)") || (opposites[t]?.contains(where: ws.contains) ?? false) { return -1 }
        if ws.contains(t) { return 10 }
        if let syn = synonyms[t]?.firstIndex(where: { s in ws.contains { $0.hasPrefix(s) } }) { return syn == 0 ? 9 : 8 }
        if ws.contains(where: { $0.hasPrefix(t) }) { return 6 }
        return hay.contains(t) ? 2 : 0
    }

    struct Scored: Equatable {
        var score: Double
        /// Indexes into the query tokens.
        var missing: [Int]
        var composite: Bool
    }

    /// nil when the name contradicts the query or lacks too many of its words.
    static func score(tokens: [String], item: FoodItem) -> Scored? {
        let hay = FoodText.searchKey(name: item.name, brand: item.brand)
        let ws = words(hay)
        var score = 0.0
        var literal = 0
        var missing: [Int] = []
        for (i, t) in tokens.enumerated() {
            let s = tokenScore(t, words: ws, hay: hay)
            if s < 0 { return nil }
            if s == 0 { missing.append(i) }
            if s == 10 || s == 6 { literal += 1 }
            score += Double(s)
        }
        // A partial match needs more than half of the query's own words (not synonyms: "white" + "boiled" is cabbage).
        if !missing.isEmpty && literal < tokens.count - maxMissing(tokens.count) { return nil }
        if let first = ws.first, let t0 = tokens.first, first.hasPrefix(t0) { score += 5 }
        score += sourceWeight[item.source] ?? 0
        score -= Double(min(ws.count, 20)) * 0.2

        // Packaged dishes and meal kits mention the food among many others ("… with rice noodles … meal kit").
        var composite = false
        if item.source == "off" || item.source == "usda" {
            let extra = words(item.name).filter { w in !tokens.contains { w.hasPrefix($0) } }
            composite = extra.count > compositeExtraWords || extra.contains(where: compositeWords.contains)
            if composite { score -= 8 }
        }
        return Scored(score: score, missing: missing, composite: composite)
    }

    private static func matchInfo(words qws: [String], tokens: [String], item: FoodItem,
                                  scored s: Scored) -> (FoodItem.Confidence, String?) {
        var warnings: [String] = []
        if !s.missing.isEmpty { warnings.append("name lacks " + s.missing.map { "\"\(qws[$0])\"" }.joined(separator: ", ")) }
        if s.composite { warnings.append("looks like a mixed dish or meal kit, not a single food") }
        // AFCD and the user's own foods are trusted; upstream label data is checked against the food asked for.
        if item.source == "off" || item.source == "usda",
           let problem = FoodPlausibility.categoryProblem(tokens: tokens, proteinPer100g: item.proteinPer100g,
                                                          kcalPer100g: item.kcalPer100g) {
            warnings.append(problem)
        }
        return warnings.isEmpty ? (.high, nil) : (.low, warnings.joined(separator: "; "))
    }

    /// Order: confident custom and AFCD foods, confident upstream products, then every low-confidence match; by score
    /// within each. Foods that contradict the query or lack too many of its words are dropped.
    static func rank(_ query: String, _ items: [FoodItem], limit: Int = 25) -> [FoodItem] {
        let qws = queryWords(query)
        let tokens = qws.map(stem)
        guard !tokens.isEmpty else { return [] }
        var seen = Set<String>()
        var scored: [(item: FoodItem, score: Double)] = []
        for item in items where seen.insert(item.id).inserted {
            guard let s = score(tokens: tokens, item: item) else { continue }
            var ranked = item
            (ranked.confidence, ranked.warning) = matchInfo(words: qws, tokens: tokens, item: item, scored: s)
            scored.append((ranked, s.score))
        }
        func tier(_ f: FoodItem) -> Int { f.confidence == .low ? 2 : f.source == "custom" || f.source == "afcd" ? 0 : 1 }
        scored.sort { a, b in
            if tier(a.item) != tier(b.item) { return tier(a.item) < tier(b.item) }
            return a.score != b.score ? a.score > b.score : a.item.name < b.item.name
        }
        return scored.prefix(limit).map(\.item)
    }
}

/// Per-100 g ranges for a few foods people log by generic name (backend/src/foods/plausibility.ts CATEGORIES), keyed
/// on the query's stemmed tokens. Upstream products outside the range are low confidence.
enum FoodPlausibility {
    private struct Category: Sendable {
        let label: String
        let when: @Sendable ([String]) -> Bool
        let kcal: ClosedRange<Double>
        let protein: ClosedRange<Double>
    }

    private static let starches: Set<String> = ["rice", "noodle", "pasta", "spaghetti", "macaroni", "penne",
                                                "fettuccine", "quinoa", "couscous"]
    private static let eggWords: Set<String> = ["egg", "whole", "chicken", "cooked", "boiled", "hard", "soft",
                                                "poached", "fried", "scrambled", "raw", "large", "free", "range"]

    private static let categories: [Category] = [
        Category(label: "cooked rice, pasta or noodles",
                 when: { t in t.contains(where: starches.contains) && t.contains { ["cooked", "boiled", "steamed"].contains($0) } },
                 kcal: 40...200, protein: 0...10),
        Category(label: "whole egg",
                 when: { t in t.contains("egg") && t.allSatisfy(eggWords.contains) },
                 kcal: 100...260, protein: 9...17),
    ]

    /// Why the food is implausible as the food `tokens` asks for, or nil.
    static func categoryProblem(tokens: [String], proteinPer100g: Double, kcalPer100g: Double?) -> String? {
        for c in categories where c.when(tokens) {
            if let kcal = kcalPer100g, !c.kcal.contains(kcal) {
                return "\(NumberText.short(kcal, maxFractionDigits: 1)) kcal per 100 g is outside "
                    + "\(Int(c.kcal.lowerBound))–\(Int(c.kcal.upperBound)) for \(c.label)"
            }
            if !c.protein.contains(proteinPer100g) {
                return "\(NumberText.short(proteinPer100g, maxFractionDigits: 1)) g protein per 100 g is outside "
                    + "\(Int(c.protein.lowerBound))–\(Int(c.protein.upperBound)) for \(c.label)"
            }
        }
        return nil
    }
}
