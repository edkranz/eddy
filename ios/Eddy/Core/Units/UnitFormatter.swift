import Foundation

enum UnitSystem: String, Codable, CaseIterable, Sendable {
    case metric, imperial
}

/// Converts kg ↔ lb for display and input only. Stored values are always kg.
struct UnitFormatter: Sendable, Equatable {
    static let kgPerLb = 0.45359237

    var system: UnitSystem

    var weightUnit: String { system == .metric ? "kg" : "lb" }

    /// kg → the number shown to the user.
    func displayWeight(_ kg: Double) -> Double {
        system == .metric ? kg : kg / Self.kgPerLb
    }

    /// The number the user typed → kg for storage. Rounded to 0.001 kg to avoid float noise.
    func kg(fromInput value: Double) -> Double {
        let kg = system == .metric ? value : value * Self.kgPerLb
        return (kg * 1000).rounded() / 1000
    }

    /// "62.5 kg", "137.8 lb". Trailing zeros are dropped.
    func format(kg: Double) -> String {
        "\(Self.trim(displayWeight(kg))) \(weightUnit)"
    }

    /// Pound steps for loads the engine suggests (the engine works in kg).
    static let targetStepLb = 2.5

    /// A load the engine suggested: kg unchanged for metric; for imperial, snapped to the 2.5 lb grid so
    /// it can be loaded with lb plates. `roundUp` (a load increase) takes the first step at or above the
    /// suggestion, so an increase never rounds back to the weight just lifted; otherwise the nearest step.
    func formatTarget(kg: Double, roundUp: Bool) -> String {
        guard system == .imperial else { return format(kg: kg) }
        let lb = displayWeight(kg)
        let step = Self.targetStepLb
        let steps = roundUp ? ((lb - 0.01) / step).rounded(.up) : (lb / step).rounded()
        return "\(Self.trim(steps * step)) \(weightUnit)"
    }

    /// Number only, for text fields: "62.5".
    func inputString(kg: Double?) -> String {
        guard let kg else { return "" }
        return Self.trim(displayWeight(kg))
    }

    static func trim(_ v: Double, maxFractionDigits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(0...maxFractionDigits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// "1:30" for 90 seconds, "45s" under a minute.
    static func duration(_ seconds: Double) -> String {
        let s = Int(safely: seconds.rounded()) ?? 0
        return s < 60 ? "\(s)s" : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "5.20 km" or "3.23 mi".
    func distance(meters: Double) -> String {
        system == .metric
            ? String(format: "%.2f km", meters / 1000)
            : String(format: "%.2f mi", meters / 1609.344)
    }
}
