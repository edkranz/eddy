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
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s)s" : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "5.20 km" or "3.23 mi".
    func distance(meters: Double) -> String {
        system == .metric
            ? String(format: "%.2f km", meters / 1000)
            : String(format: "%.2f mi", meters / 1609.344)
    }
}
