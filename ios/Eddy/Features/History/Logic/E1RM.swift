import Foundation

/// `exercises.tracking_type` raw values (contracts §4).
enum TrackingTypes {
    static let weightReps = "weight_reps"
    static let bodyweightReps = "bodyweight_reps"
    static let hold = "hold"
    static let repsPerSide = "reps_per_side"
    static let holdPerSide = "hold_per_side"
    static let duration = "duration"
    static let distanceDuration = "distance_duration"

    static func isHold(_ trackingType: String) -> Bool { trackingType == hold || trackingType == holdPerSide }
}

struct LoadSet: Sendable, Equatable {
    var type: String
    var weightKg: Double? = nil
    var addedKg: Double? = nil
    var assistKg: Double? = nil
    var reps: Int? = nil
    var rir: Int? = nil
}

struct LoadContext: Sendable, Equatable {
    var trackingType: String
    var bwFactor: Double?
    var bodyweightKg: Double?
}

struct EffectiveLoad: Sendable, Equatable {
    var kg: Double
    var approximate: Bool
}

struct E1RMValue: Sendable, Equatable {
    var value: Double
    var loadKg: Double
    var approximate: Bool
}

struct BodyweightPoint: Sendable, Equatable {
    var at: Date
    var kg: Double
}

/// Swift mirror of backend/src/engine/e1rm.ts. Both are tested against backend/src/engine/__fixtures__/e1rm.json.
enum E1RM {
    static let maxReps = 10
    static let defaultRIR = 2
    static let maxRIR = 5

    static func isEligible(_ type: String) -> Bool {
        type == "normal" || type == "failure" || type == "drop"
    }

    static func effectiveLoad(_ set: LoadSet, _ ctx: LoadContext) -> EffectiveLoad? {
        switch ctx.trackingType {
        case TrackingTypes.weightReps, TrackingTypes.repsPerSide:
            guard let weight = set.weightKg, weight > 0 else { return nil }
            return EffectiveLoad(kg: weight, approximate: false)
        case TrackingTypes.bodyweightReps:
            guard let bw = ctx.bodyweightKg, bw > 0, let factor = ctx.bwFactor, factor > 0 else { return nil }
            let assist = set.assistKg ?? 0
            let kg = bw * factor + (set.addedKg ?? 0) - assist
            return kg > 0 ? EffectiveLoad(kg: kg, approximate: assist > 0) : nil
        default:
            return nil
        }
    }

    static func effectiveRIR(_ set: LoadSet) -> Int {
        if let rir = set.rir { return min(maxRIR, max(0, rir)) }
        return set.type == "failure" ? 0 : defaultRIR
    }

    static func estimate(_ set: LoadSet, _ ctx: LoadContext) -> E1RMValue? {
        guard isEligible(set.type), let reps = set.reps, (1...maxReps).contains(reps),
              let load = effectiveLoad(set, ctx) else { return nil }
        let value = load.kg * (1 + Double(reps + effectiveRIR(set)) / 30)
        return E1RMValue(value: value, loadKg: load.kg, approximate: load.approximate)
    }

    /// Latest point at or before `date`, or the earliest point when `date` precedes all. `points` sorted ascending.
    static func bodyweight(at date: Date, in points: [BodyweightPoint]) -> Double? {
        guard let first = points.first else { return nil }
        var result = first.kg
        for point in points {
            if point.at <= date { result = point.kg } else { break }
        }
        return result
    }

    static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
}
