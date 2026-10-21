import Foundation
import Synchronization

/// Exercise search: Swift port of backend/src/exercises/ranking.ts (the `search_exercises` MCP tool). Both run the
/// shared fixture data/test-fixtures/exercise-search.json, so change them together.
///
/// Normalise (lowercase, no diacritics/punctuation, "push-ups"/"pushup" → "push up", simple plurals, rdl/ohp/db/…
/// synonyms), then rank: exact name, id or alias › name starts with the query › every word a whole word › every word
/// a word prefix › fuzzy (typos) › alias-only. Ties: preferred first, times logged, fewer words, easier level, shorter
/// name. `rank` leaves out exercises the athlete avoids (`user_exercise_settings.preference`) unless `includeAvoided`, as
/// `search_exercises` does; the app's library passes true (it lists and marks them), and the pickers and the swap sheet
/// drop them before they rank (`ExerciseFilter.results`).
/// Lexical by design; semantic search would add a model for no gain on short, well-named exercises.
enum ExerciseSearch {
    struct Candidate: Sendable, Equatable {
        let id: String
        let name: String
        let aliases: [String]
        let level: String?
    }

    struct Ranked<Item> {
        let item: Item
        /// 0 exact name, id or alias · 1 starts with · 2 whole words · 3 word prefixes · 4 fuzzy · 5 alias only.
        let tier: Int
    }

    // MARK: Normalisation

    private static let compoundPrefixes = ["push", "pull", "chin", "sit", "step"]
    private static let irregular = ["calves": "calf"]
    private static let synonyms: [String: [String]] = [
        "db": ["dumbbell"], "bb": ["barbell"], "kb": ["kettlebell"], "bw": ["bodyweight"],
        "rdl": ["romanian", "deadlift"], "sldl": ["stiff", "legged", "deadlift"], "ohp": ["overhead", "press"],
        "hspu": ["handstand", "push", "up"], "bss": ["bulgarian", "split", "squat"], "ghr": ["glute", "ham", "raise"],
        "1": ["one"], "single": ["one"],
    ]
    private static let phrases: [(String, String, [String])] = [
        ("pull", "down", ["pulldown"]), ("push", "down", ["pushdown"]), ("pull", "over", ["pullover"]),
        ("skull", "crusher", ["skullcrusher"]), ("t", "bar", ["tbar"]), ("dead", "lift", ["deadlift"]),
        ("kettle", "bell", ["kettlebell"]), ("dumb", "bell", ["dumbbell"]), ("bar", "bell", ["barbell"]),
        ("hyper", "extension", ["hyperextension"]), ("lat", "raise", ["lateral", "raise"]),
    ]

    /// presses → press, flyes/flies → fly, lunges → lunge, ups → up.
    static func singularize(_ w: String) -> String {
        if let irr = irregular[w] { return irr }
        if w.count < 3 { return w }
        if w.count > 4 && w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if ["sses", "shes", "ches", "xes", "zes", "yes"].contains(where: w.hasSuffix) { return String(w.dropLast(2)) }
        if ["ss", "us", "is"].contains(where: w.hasSuffix) { return w }
        if w.hasSuffix("s") { return String(w.dropLast()) }
        return w
    }

    static func tokens(_ input: String) -> [String] {
        let apostrophes: Set<UInt32> = [0x27, 0x2019, 0x60]
        var raw: [String] = []
        var current = String.UnicodeScalarView()
        for s in input.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            if (0x300...0x36F).contains(s.value) || apostrophes.contains(s.value) { continue }
            if ("a"..."z").contains(s) || ("0"..."9").contains(s) {
                current.append(s)
            } else if !current.isEmpty {
                raw.append(String(current))
                current = String.UnicodeScalarView()
            }
        }
        if !current.isEmpty { raw.append(String(current)) }

        let split = raw.flatMap { t -> [String] in
            for p in compoundPrefixes where t == p + "up" || t == p + "ups" { return [p, String(t.dropFirst(p.count))] }
            return [t]
        }
        let words = split.map(singularize).flatMap { synonyms[$0] ?? [$0] }
        var out: [String] = []
        var i = 0
        while i < words.count {
            if i + 1 < words.count, let phrase = phrases.first(where: { $0.0 == words[i] && $0.1 == words[i + 1] }) {
                out.append(contentsOf: phrase.2)
                i += 2
            } else {
                out.append(words[i])
                i += 1
            }
        }
        return out
    }

    static func normalize(_ input: String) -> String { tokens(input).joined(separator: " ") }

    // MARK: Matching

    /// Optimal string alignment distance (Levenshtein plus adjacent transpositions). Keeps three rows (the
    /// transposition looks two back) instead of the whole matrix: it runs for many words per keystroke.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a.utf8), b = Array(b.utf8)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var twoBack = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var v = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] { v = min(v, twoBack[j - 2] + 1) }
                current[j] = v
            }
            (twoBack, previous, current) = (previous, current, twoBack)
        }
        return previous[b.count]
    }

    private static func tolerance(_ length: Int) -> Int { length <= 3 ? 0 : length <= 6 ? 1 : 2 }

    private static func fuzzyToken(_ q: String, _ w: String) -> Bool {
        if w.hasPrefix(q) { return true }
        let tol = tolerance(q.count)
        if tol == 0 { return false }
        if abs(w.count - q.count) <= tol && editDistance(q, w) <= tol { return true }
        return q.count >= 4 && w.count > q.count && editDistance(q, String(w.prefix(q.count))) <= 1
    }

    private struct Text: Sendable {
        let tokens: [String]
        let text: String
        let compact: String
        init(_ label: String) {
            tokens = ExerciseSearch.tokens(label)
            text = tokens.joined(separator: " ")
            compact = tokens.joined()
        }
    }

    /// Exercise names, aliases and ids barely change, so their tokens are computed once per label.
    private static let prepared = Mutex<[String: Text]>([:])

    private static func label(_ s: String) -> Text {
        if let cached = prepared.withLock({ $0[s] }) { return cached }
        let t = Text(s)
        prepared.withLock { $0[s] = t }
        return t
    }

    private static func labelTier(_ q: Text, _ n: Text) -> Int? {
        if n.text == q.text || n.compact == q.compact { return 0 }
        if n.text.hasPrefix(q.text) || n.compact.hasPrefix(q.compact) { return 1 }
        if q.tokens.allSatisfy({ n.tokens.contains($0) }) { return 2 }
        if q.tokens.allSatisfy({ t in n.tokens.contains { $0.hasPrefix(t) } }) { return 3 }
        if q.tokens.allSatisfy({ t in n.tokens.contains { fuzzyToken(t, $0) } }) { return 4 }
        let tol = tolerance(q.compact.count)
        if abs(n.compact.count - q.compact.count) <= tol && editDistance(q.compact, n.compact) <= tol { return 4 }
        return nil
    }

    private static let levelRank = ["beginner": 0, "intermediate": 1, "expert": 2]

    /// Sort keys for one match, in comparison order.
    private struct Scored {
        let index: Int, tier: Int, sub: Int, preferred: Bool, used: Int, words: Int, level: Int, length: Int
        let text: String, id: String
    }

    /// Matching items, best first. `history`: exercise id → times logged. `preferences`: exercise id → avoid | prefer:
    /// avoided exercises are dropped unless `includeAvoided`, and preferred ones lead their tier, ahead of times logged
    /// (a preference never outranks a better tier).
    static func rank<Item>(_ query: String, _ items: [Item], history: [String: Int] = [:],
                           preferences: [String: ExercisePreference] = [:], includeAvoided: Bool = false,
                           candidate: (Item) -> Candidate) -> [Ranked<Item>] {
        let q = Text(query)
        if q.tokens.isEmpty { return [] }
        var scored: [Scored] = []
        for (index, item) in items.enumerated() {
            let c = candidate(item)
            let preference = preferences[c.id]
            if preference == .avoid && !includeAvoided { continue }
            let name = label(c.name)
            var tier = labelTier(q, name)
            var sub = 0
            if tier != 0 && label(c.id.replacingOccurrences(of: "-", with: " ")).text == q.text { tier = 0 }
            if tier != 0 {
                let aliasTier = c.aliases.compactMap { labelTier(q, label($0)) }.min()
                if aliasTier == 0 {
                    tier = 0
                    sub = 1
                } else if let aliasTier, tier == nil {
                    tier = 5
                    sub = aliasTier
                }
            }
            guard var t = tier else { continue }
            let used = history[c.id] ?? 0
            if used > 0 && t > 1 { t -= 1 }
            scored.append(Scored(index: index, tier: t, sub: sub, preferred: preference == .prefer, used: used, words: name.tokens.count,
                                 level: levelRank[c.level ?? ""] ?? 1, length: name.text.count, text: name.text, id: c.id))
        }
        scored.sort { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.sub != b.sub { return a.sub < b.sub }
            if a.preferred != b.preferred { return a.preferred }
            if a.used != b.used { return a.used > b.used }
            if a.words != b.words { return a.words < b.words }
            if a.level != b.level { return a.level < b.level }
            if a.length != b.length { return a.length < b.length }
            if a.text != b.text { return a.text < b.text }
            return a.id < b.id
        }
        return scored.map { Ranked(item: items[$0.index], tier: $0.tier) }
    }

    static func rank(_ query: String, _ candidates: [Candidate], history: [String: Int] = [:],
                     preferences: [String: ExercisePreference] = [:], includeAvoided: Bool = false) -> [Ranked<Candidate>] {
        rank(query, candidates, history: history, preferences: preferences, includeAvoided: includeAvoided) { $0 }
    }
}
