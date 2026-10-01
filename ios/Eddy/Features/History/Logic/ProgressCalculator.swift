import Foundation

struct ProgressSetInput: Sendable, Equatable {
    var setId: String
    var workoutId: String
    var startedAt: Date
    var type: String
    var weightKg: Double? = nil
    var addedKg: Double? = nil
    var assistKg: Double? = nil
    var reps: Int? = nil
    var holdS: Double? = nil
    var rir: Int? = nil

    var loadSet: LoadSet {
        LoadSet(type: type, weightKg: weightKg, addedKg: addedKg, assistKg: assistKg, reps: reps, rir: rir)
    }
}

struct ProgressInput: Sendable {
    var trackingType: String
    var bwFactor: Double?
    var timeZoneId: String
    var bodyweights: [BodyweightPoint]
    var sets: [ProgressSetInput]
}

enum PRKind: String, Sendable, CaseIterable {
    case heaviestWeight = "heaviest_weight"
    case bestE1RM = "best_e1rm"
    case bestVolumeSet = "best_volume_set"
    case longestHold = "longest_hold"
    case mostRepsAtWeight = "most_reps_at_weight"
}

struct PRRecord: Sendable, Equatable, Identifiable {
    var kind: PRKind
    var value: Double
    var at: Date
    var workoutId: String
    var setId: String
    var weightKg: Double?
    var reps: Int?
    var holdS: Double?
    var id: String { "\(kind.rawValue)-\(setId)" }
}

struct E1RMPoint: Sendable, Equatable, Identifiable {
    var at: Date
    var value: Double
    var approximate: Bool
    var id: Date { at }
}

struct BestSetPoint: Sendable, Equatable, Identifiable {
    var at: Date
    var workoutId: String
    var setId: String
    var weightKg: Double?
    var reps: Int?
    var holdS: Double?
    var e1rm: Double?
    var id: String { workoutId }
}

struct VolumePoint: Sendable, Equatable, Identifiable {
    var week: String
    var weekStart: Date
    var kg: Double
    var id: String { week }
}

struct ProgressResult: Sendable, Equatable {
    var e1rm: [E1RMPoint]
    var bestSets: [BestSetPoint]
    var prs: [PRRecord]
    var volume: [VolumePoint]

    static let empty = ProgressResult(e1rm: [], bestSets: [], prs: [], volume: [])
}

/// Swift mirror of backend/src/exercises/progress.ts (rules in plan Task 3). Tested against progress.json.
enum ProgressCalculator {
    private struct Enriched {
        let set: ProgressSetInput
        let estimate: E1RMValue?
        let load: EffectiveLoad?
        let key: Double?
        let index: Int
    }

    static func weightKey(_ set: ProgressSetInput, trackingType: String) -> Double? {
        switch trackingType {
        case TrackingTypes.weightReps, TrackingTypes.repsPerSide:
            return set.weightKg
        case TrackingTypes.bodyweightReps:
            return (set.addedKg ?? 0) - (set.assistKg ?? 0)
        default:
            return nil
        }
    }

    static func compute(_ input: ProgressInput) -> ProgressResult {
        let calendar = EddyCalendar.calendar(timeZoneId: input.timeZoneId)
        let weights = input.bodyweights.sorted { $0.at < $1.at }
        let hold = TrackingTypes.isHold(input.trackingType)

        let ordered = input.sets.enumerated().sorted { a, b in
            a.element.startedAt == b.element.startedAt ? a.offset < b.offset : a.element.startedAt < b.element.startedAt
        }
        let enriched: [Enriched] = ordered.enumerated().map { position, pair in
            let set = pair.element
            let ctx = LoadContext(trackingType: input.trackingType, bwFactor: input.bwFactor,
                                  bodyweightKg: E1RM.bodyweight(at: set.startedAt, in: weights))
            return Enriched(set: set,
                            estimate: E1RM.estimate(set.loadSet, ctx),
                            load: set.type == "warmup" ? nil : E1RM.effectiveLoad(set.loadSet, ctx),
                            key: weightKey(set, trackingType: input.trackingType),
                            index: position)
        }

        var workoutOrder: [String] = []
        var groups: [String: [Enriched]] = [:]
        for e in enriched {
            if groups[e.set.workoutId] == nil { workoutOrder.append(e.set.workoutId) }
            groups[e.set.workoutId, default: []].append(e)
        }

        var e1rmPoints: [E1RMPoint] = []
        var bestSets: [BestSetPoint] = []
        for workoutId in workoutOrder {
            let eligible = (groups[workoutId] ?? []).filter { E1RM.isEligible($0.set.type) }
            guard let first = eligible.first else { continue }
            let byE1RM = argmax(eligible.filter { $0.estimate != nil }) { $0.estimate?.value ?? 0 }
            if let byE1RM, let estimate = byE1RM.estimate {
                e1rmPoints.append(E1RMPoint(at: first.set.startedAt, value: E1RM.round1(estimate.value), approximate: estimate.approximate))
            }
            let best = byE1RM ?? argmax(eligible) { fallbackScore($0, hold: hold) } ?? first
            bestSets.append(BestSetPoint(at: first.set.startedAt, workoutId: workoutId, setId: best.set.setId,
                                         weightKg: best.key, reps: best.set.reps, holdS: best.set.holdS,
                                         e1rm: best.estimate.map { E1RM.round1($0.value) }))
        }

        var weekly: [String: (start: Date, kg: Double)] = [:]
        for e in enriched where e.set.type != "warmup" {
            guard let load = e.load, let reps = e.set.reps, reps > 0 else { continue }
            let start = EddyCalendar.weekStart(of: e.set.startedAt, calendar: calendar)
            let key = EddyCalendar.dayKey(start, calendar: calendar)
            weekly[key, default: (start: start, kg: 0)].kg += load.kg * Double(reps)
        }
        let volume = weekly.sorted { $0.key < $1.key }
            .map { VolumePoint(week: $0.key, weekStart: $0.value.start, kg: E1RM.round1($0.value.kg)) }

        return ProgressResult(e1rm: e1rmPoints, bestSets: bestSets, prs: personalRecords(enriched), volume: volume)
    }

    // MARK: - PRs

    private static func personalRecords(_ enriched: [Enriched]) -> [PRRecord] {
        let eligible = enriched.filter { E1RM.isEligible($0.set.type) }
        var prs: [PRRecord] = []

        if let e = argmax(eligible.filter { ($0.key ?? 0) > 0 }, { $0.key ?? 0 }), let key = e.key {
            prs.append(record(.heaviestWeight, key, e))
        }
        if let e = argmax(eligible.filter { $0.estimate != nil }, { $0.estimate?.value ?? 0 }), let estimate = e.estimate {
            prs.append(record(.bestE1RM, E1RM.round1(estimate.value), e))
        }
        if let e = argmax(eligible.filter { $0.load != nil && ($0.set.reps ?? 0) > 0 }, volume) {
            prs.append(record(.bestVolumeSet, E1RM.round1(volume(e)), e))
        }
        if let e = argmax(eligible.filter { ($0.set.holdS ?? 0) > 0 }, { $0.set.holdS ?? 0 }), let hold = e.set.holdS {
            prs.append(record(.longestHold, hold, e))
        }

        let candidates = eligible
            .filter { $0.key != nil && ($0.set.reps ?? 0) > 0 }
            .sorted { a, b in
                let ka = roundKey(a.key ?? 0), kb = roundKey(b.key ?? 0)
                if ka != kb { return ka > kb }
                let ra = a.set.reps ?? 0, rb = b.set.reps ?? 0
                if ra != rb { return ra > rb }
                return a.index < b.index
            }
        var bestReps = 0
        for e in candidates {
            let reps = e.set.reps ?? 0
            if reps > bestReps {
                bestReps = reps
                prs.append(record(.mostRepsAtWeight, Double(reps), e))
            }
        }
        return prs
    }

    // MARK: - Helpers

    /// First item with the strictly highest score wins ties.
    private static func argmax(_ items: [Enriched], _ score: (Enriched) -> Double) -> Enriched? {
        var best: Enriched?
        var bestScore = -Double.infinity
        for item in items {
            let s = score(item)
            if s > bestScore {
                best = item
                bestScore = s
            }
        }
        return best
    }

    private static func roundKey(_ key: Double) -> Double { (key * 100).rounded() / 100 }

    private static func volume(_ e: Enriched) -> Double { (e.load?.kg ?? 0) * Double(e.set.reps ?? 0) }

    private static func fallbackScore(_ e: Enriched, hold: Bool) -> Double {
        if hold { return e.set.holdS ?? 0 }
        if let load = e.load, let reps = e.set.reps, reps > 0 { return load.kg * Double(reps) }
        return Double(e.set.reps ?? 0)
    }

    private static func record(_ kind: PRKind, _ value: Double, _ e: Enriched) -> PRRecord {
        PRRecord(kind: kind, value: value, at: e.set.startedAt, workoutId: e.set.workoutId, setId: e.set.setId,
                 weightKg: e.key, reps: e.set.reps, holdS: e.set.holdS)
    }
}
