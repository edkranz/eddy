import Foundation

struct WarmupSet: Equatable, Sendable {
    var weightKg: Double
    var reps: Int
}

/// Ramp to the working weight: empty bar ×10 (barbell only), then 40% ×5, 60% ×3, 80% ×2.
/// Weights are rounded to the loading increment, never below the bar, strictly increasing,
/// and strictly below the working weight.
enum WarmupGenerator {
    static let ramp: [(fraction: Double, reps: Int)] = [(0.4, 5), (0.6, 3), (0.8, 2)]

    /// - Parameters:
    ///   - barKg: the bar weight for barbell exercises, nil otherwise.
    ///   - incrementKg: smallest total jump (2 × smallest plate for barbells, e.g. 2.5; 2 for dumbbells).
    static func generate(workingKg: Double, barKg: Double?, incrementKg: Double) -> [WarmupSet] {
        guard workingKg > 0, incrementKg > 0 else { return [] }
        var out: [WarmupSet] = []
        let floor = barKg ?? 0
        if let barKg, workingKg > barKg {
            out.append(WarmupSet(weightKg: barKg, reps: 10))
        }
        for step in ramp {
            let raw = workingKg * step.fraction
            let rounded = max(floor, (raw / incrementKg).rounded() * incrementKg)
            let weight = (rounded * 1000).rounded() / 1000
            guard weight > 0, weight < workingKg else { continue }
            if let last = out.last, weight <= last.weightKg { continue }
            out.append(WarmupSet(weightKg: weight, reps: step.reps))
        }
        return out
    }

    /// Increment implied by a plate inventory: twice the smallest plate (one per side).
    static func barbellIncrement(plates: [PlateSpec]) -> Double {
        let smallest = plates.filter { $0.count > 0 }.map(\.kg).min() ?? 1.25
        return smallest * 2
    }
}
