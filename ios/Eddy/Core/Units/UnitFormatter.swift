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

    /// A weight or a count for display: `NumberText.short` with one decimal unless the caller asks for more.
    static func trim(_ v: Double, maxFractionDigits: Int = 1) -> String {
        NumberText.short(v, maxFractionDigits: maxFractionDigits)
    }

    static let metersPerMile = 1609.344

    /// "5.2 km", "5.25 km", "10 km"; "3.23 mi" for imperial. Up to two decimals, trailing zeros dropped (the one rule
    /// for a measured distance: a set, an imported activity, a matched run; `RunFormat.targetDistance` for a plan).
    func distance(meters: Double) -> String {
        distance(meters: meters, maxFractionDigits: 2)
    }

    func distance(meters: Double, maxFractionDigits: Int) -> String {
        system == .metric
            ? "\(Self.trim(meters / 1000, maxFractionDigits: maxFractionDigits)) km"
            : "\(Self.trim(meters / Self.metersPerMile, maxFractionDigits: maxFractionDigits)) mi"
    }

    /// "5:08/km" or "8:16/mi" from a pace in seconds per km. Whole seconds, rounded down (308.5 s/km is 5:08), as a
    /// running watch shows it.
    func pace(secondsPerKm: Double) -> String {
        let perUnit = system == .metric ? secondsPerKm : secondsPerKm * Self.metersPerMile / 1000
        return TimeText.clock(perUnit, rounding: .down) + (system == .metric ? "/km" : "/mi")
    }
}
