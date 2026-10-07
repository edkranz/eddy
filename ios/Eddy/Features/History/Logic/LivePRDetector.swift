import Foundation

/// A personal record one set (or a workout's running total) can set. The set kinds are History's `PRKind`s, measured
/// the same way; the workout kinds are one exercise's totals in one workout.
enum AchievementKind: String, Sendable, CaseIterable, Comparable {
    case heaviestWeight = "heaviest_weight"
    case bestE1RM = "best_e1rm"
    case mostRepsAtWeight = "most_reps_at_weight"
    case longestHold = "longest_hold"
    case bestVolumeSet = "best_volume_set"
    /// Σ load × reps of the exercise in one workout.
    case sessionVolume = "session_volume"
    /// Σ reps of a bodyweight exercise in one workout.
    case sessionReps = "session_reps"

    init(_ kind: PRKind) {
        switch kind {
        case .heaviestWeight: self = .heaviestWeight
        case .bestE1RM: self = .bestE1RM
        case .mostRepsAtWeight: self = .mostRepsAtWeight
        case .longestHold: self = .longestHold
        case .bestVolumeSet: self = .bestVolumeSet
        }
    }

    /// Most significant first: weight, e1RM, reps, hold, set volume, then the workout totals.
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    static func < (a: AchievementKind, b: AchievementKind) -> Bool { a.rank < b.rank }

    var isSessionTotal: Bool { self == .sessionVolume || self == .sessionReps }
}

/// One record set: its kind, the new value (kg for loads and volumes, reps, seconds) and the record it beat.
struct Achievement: Sendable, Equatable {
    var kind: AchievementKind
    var value: Double
    /// `mostRepsAtWeight`: the load the reps were done at (`ProgressCalculator.weightKey`).
    var weightKey: Double?
    /// The previous record, nil when there was none of this kind yet.
    var previous: Double?
}

/// What one logged set measures for PR purposes: the same quantities `ProgressCalculator` uses (weight key, e1RM,
/// effective load), so History and the live workout agree on what a record is.
struct PRMeasure: Sendable, Equatable {
    var eligible: Bool
    var warmup: Bool
    var key: Double?
    var e1rm: Double?
    /// Effective load in kg (bodyweight × factor ± added/assisted for bodyweight exercises); nil for warm-ups.
    var load: Double?
    var reps: Int?
    var hold: Double?

    init(_ set: ProgressSetInput, trackingType: String, bwFactor: Double?, bodyweights: [BodyweightPoint]) {
        let ctx = LoadContext(trackingType: trackingType, bwFactor: bwFactor,
                              bodyweightKg: E1RM.bodyweight(at: set.startedAt, in: bodyweights))
        eligible = E1RM.isEligible(set.type)
        warmup = set.type == "warmup"
        key = ProgressCalculator.weightKey(set, trackingType: trackingType)
        e1rm = E1RM.estimate(set.loadSet, ctx)?.value
        load = warmup ? nil : E1RM.effectiveLoad(set.loadSet, ctx)?.kg
        reps = set.reps
        hold = set.holdS
    }

    var positiveReps: Int? { reps.flatMap { $0 > 0 ? $0 : nil } }
    /// Load × reps of an eligible set (History's best-set volume).
    var setVolume: Double? {
        guard eligible, let load, let reps = positiveReps else { return nil }
        return load * Double(reps)
    }
    /// What the set adds to the workout's volume: every non-warm-up set with a load (History's weekly volume rule).
    var volumeContribution: Double {
        guard !warmup, let load, let reps = positiveReps else { return 0 }
        return load * Double(reps)
    }
    var repsContribution: Int { warmup ? 0 : (positiveReps ?? 0) }

    /// Weight keys compare at 0.01 kg, like `ProgressCalculator`'s rep records.
    static func roundKey(_ key: Double) -> Double { (key * 100).rounded() / 100 }
}

/// The best of every record kind over an exercise's earlier workouts, computed once per exercise per live workout so
/// a ticked set is compared in O(sets of that exercise in this workout).
struct PRBaseline: Sendable, Equatable {
    /// The most reps done at `key` or any heavier load (a staircase: keys descending, reps ascending).
    struct RepMark: Sendable, Equatable {
        var key: Double
        var reps: Int
    }

    var trackingType: String
    var bwFactor: Double?
    /// Sorted ascending by date.
    var bodyweights: [BodyweightPoint]
    /// At least one eligible working set in an earlier workout. Without it nothing is a record (no first-time spam).
    var hasHistory = false
    var heaviest: Double?
    var bestE1RM: Double?
    var bestSetVolume: Double?
    var longestHold: Double?
    var repMarks: [RepMark] = []
    var bestSessionVolume: Double?
    var bestSessionReps: Int?

    init(trackingType: String, bwFactor: Double?, bodyweights: [BodyweightPoint], history: [ProgressSetInput]) {
        self.trackingType = trackingType
        self.bwFactor = bwFactor
        self.bodyweights = bodyweights.sorted { $0.at < $1.at }
        var repsByKey: [Double: Int] = [:]
        var volumeByWorkout: [String: Double] = [:]
        var repsByWorkout: [String: Int] = [:]
        for set in history {
            let m = measure(set)
            volumeByWorkout[set.workoutId, default: 0] += m.volumeContribution
            repsByWorkout[set.workoutId, default: 0] += m.repsContribution
            guard m.eligible else { continue }
            hasHistory = true
            if let key = m.key, key > 0 { heaviest = max(heaviest ?? key, key) }
            if let e = m.e1rm { bestE1RM = max(bestE1RM ?? e, e) }
            if let v = m.setVolume { bestSetVolume = max(bestSetVolume ?? v, v) }
            if let h = m.hold, h > 0 { longestHold = max(longestHold ?? h, h) }
            if let key = m.key, let reps = m.positiveReps {
                let k = PRMeasure.roundKey(key)
                repsByKey[k] = max(repsByKey[k] ?? 0, reps)
            }
        }
        var best = 0
        for (key, reps) in repsByKey.sorted(by: { $0.key > $1.key }) where reps > best {
            best = reps
            repMarks.append(RepMark(key: key, reps: reps))
        }
        bestSessionVolume = volumeByWorkout.values.filter { $0 > 0 }.max()
        if trackingType == TrackingTypes.bodyweightReps {
            bestSessionReps = repsByWorkout.values.filter { $0 > 0 }.max()
        }
    }

    func measure(_ set: ProgressSetInput) -> PRMeasure {
        PRMeasure(set, trackingType: trackingType, bwFactor: bwFactor, bodyweights: bodyweights)
    }

    /// The most reps done at `key` (rounded) or heavier in the earlier workouts; 0 when none.
    func bestReps(atOrAbove key: Double) -> Int {
        var best = 0
        for mark in repMarks {
            guard mark.key >= key else { break }
            best = mark.reps
        }
        return best
    }
}

/// Live PR detection (the workout's achievement toasts): the records a just-ticked set sets against the exercise's
/// earlier workouts and the other sets already ticked in this one. Equalling a record is not a record; warm-ups never
/// set one; an exercise with no earlier working sets sets none.
enum LivePRDetector {
    /// `others`: the exercise's other completed sets in this workout (any order). Most significant record first.
    static func evaluate(_ set: ProgressSetInput, others: [ProgressSetInput], baseline: PRBaseline) -> [Achievement] {
        guard baseline.hasHistory else { return [] }
        let m = baseline.measure(set)
        guard !m.warmup else { return [] }
        let rest = others.filter { $0.setId != set.setId }.map(baseline.measure)
        let peers = rest.filter(\.eligible)
        var out: [Achievement] = []

        func best(_ history: Double?, _ value: (PRMeasure) -> Double?) -> Double? {
            ([history] + peers.map(value)).compactMap { $0 }.max()
        }
        func check(_ kind: AchievementKind, _ value: Double?, history: Double?, _ peerValue: (PRMeasure) -> Double?) {
            guard m.eligible, let value else { return }
            let previous = best(history, peerValue)
            if previous.map({ value > $0 }) ?? true {
                out.append(Achievement(kind: kind, value: value, previous: previous))
            }
        }

        check(.heaviestWeight, m.key.flatMap { $0 > 0 ? $0 : nil }, history: baseline.heaviest) { p in
            p.key.flatMap { $0 > 0 ? $0 : nil }
        }
        check(.bestE1RM, m.e1rm, history: baseline.bestE1RM) { $0.e1rm }
        if m.eligible, let key = m.key, let reps = m.positiveReps {
            let k = PRMeasure.roundKey(key)
            let peerBest = peers.filter { p in p.key.map { PRMeasure.roundKey($0) >= k } ?? false }
                .compactMap(\.positiveReps).max() ?? 0
            let previous = max(baseline.bestReps(atOrAbove: k), peerBest)
            if reps > previous {
                out.append(Achievement(kind: .mostRepsAtWeight, value: Double(reps), weightKey: key,
                                       previous: previous > 0 ? Double(previous) : nil))
            }
        }
        check(.longestHold, m.hold.flatMap { $0 > 0 ? $0 : nil }, history: baseline.longestHold) { p in
            p.hold.flatMap { $0 > 0 ? $0 : nil }
        }
        check(.bestVolumeSet, m.setVolume, history: baseline.bestSetVolume) { $0.setVolume }

        // Workout totals: only on the set whose tick carries the running total past the earlier best.
        if let record = baseline.bestSessionVolume, m.volumeContribution > 0 {
            let before = rest.reduce(0) { $0 + $1.volumeContribution }
            let after = before + m.volumeContribution
            if before <= record, after > record {
                out.append(Achievement(kind: .sessionVolume, value: after, previous: record))
            }
        }
        if let record = baseline.bestSessionReps, m.repsContribution > 0 {
            let before = rest.reduce(0) { $0 + $1.repsContribution }
            let after = before + m.repsContribution
            if before <= record, after > record {
                out.append(Achievement(kind: .sessionReps, value: Double(after), previous: Double(record)))
            }
        }
        return out.sorted { $0.kind < $1.kind }
    }

    /// A finished workout's totals that beat every earlier workout (the finish recap; History's `PRDetector` covers
    /// the set records).
    static func sessionRecords(current: [ProgressSetInput], baseline: PRBaseline) -> [Achievement] {
        guard baseline.hasHistory else { return [] }
        let measures = current.map(baseline.measure)
        var out: [Achievement] = []
        let volume = measures.reduce(0) { $0 + $1.volumeContribution }
        if let record = baseline.bestSessionVolume, volume > record {
            out.append(Achievement(kind: .sessionVolume, value: volume, previous: record))
        }
        let reps = measures.reduce(0) { $0 + $1.repsContribution }
        if let record = baseline.bestSessionReps, reps > record {
            out.append(Achievement(kind: .sessionReps, value: Double(reps), previous: Double(record)))
        }
        return out
    }
}
