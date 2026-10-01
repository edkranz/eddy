import Foundation

/// Editable copy of a MuscleOverride. nil = use the reference value.
/// Bounds match backend engine/params.ts OVERRIDE_BOUNDS.
struct OverrideDraft: Equatable {
    static let tauRange: ClosedRange<Double> = 6...168
    static let capacityRange: ClosedRange<Double> = 1...50
    static let weeklyRange: ClosedRange<Double> = 0...60

    var tauH: Double?
    var capacityC: Double?
    var weeklyMin: Double?
    var weeklyMax: Double?

    init(tauH: Double? = nil, capacityC: Double? = nil, weeklyMin: Double? = nil, weeklyMax: Double? = nil) {
        self.tauH = tauH; self.capacityC = capacityC; self.weeklyMin = weeklyMin; self.weeklyMax = weeklyMax
    }

    init(_ o: MuscleOverride?) {
        self.init(tauH: o?.tauH, capacityC: o?.capacityC, weeklyMin: o?.weeklyTargetMin, weeklyMax: o?.weeklyTargetMax)
    }

    var isEmpty: Bool { tauH == nil && capacityC == nil && weeklyMin == nil && weeklyMax == nil }

    func errors(referenceMin: Double, referenceMax: Double) -> [String] {
        var out: [String] = []
        if let t = tauH, !Self.tauRange.contains(t) { out.append("Recovery time must be 6–168 hours.") }
        if let c = capacityC, !Self.capacityRange.contains(c) { out.append("Capacity must be 1–50 sets.") }
        if let v = weeklyMin, !Self.weeklyRange.contains(v) { out.append("Weekly minimum must be 0–60 sets.") }
        if let v = weeklyMax, !Self.weeklyRange.contains(v) { out.append("Weekly maximum must be 0–60 sets.") }
        if (weeklyMin ?? referenceMin) > (weeklyMax ?? referenceMax) {
            out.append("Weekly minimum can't be above the maximum.")
        }
        return out
    }

    func apply(to o: MuscleOverride) {
        o.tauH = tauH
        o.capacityC = capacityC
        o.weeklyTargetMin = weeklyMin
        o.weeklyTargetMax = weeklyMax
    }
}
