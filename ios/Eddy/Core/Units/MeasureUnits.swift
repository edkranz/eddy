import Foundation

/// Display/input conversion for body measurements and weights. Storage is always kg, cm or % (contracts §3).
enum MeasureUnits {
    enum Dimension: Sendable, Equatable {
        case mass, length, percent
    }

    static let kgPerLb = 0.45359237
    static let cmPerInch = 2.54

    static func storageUnit(_ dimension: Dimension) -> String {
        switch dimension {
        case .mass: return "kg"
        case .length: return "cm"
        case .percent: return "%"
        }
    }

    static func displayUnit(_ dimension: Dimension, imperial: Bool) -> String {
        switch dimension {
        case .mass: return imperial ? "lb" : "kg"
        case .length: return imperial ? "in" : "cm"
        case .percent: return "%"
        }
    }

    static func toDisplay(_ stored: Double, _ dimension: Dimension, imperial: Bool) -> Double {
        guard imperial else { return stored }
        switch dimension {
        case .mass: return stored / kgPerLb
        case .length: return stored / cmPerInch
        case .percent: return stored
        }
    }

    static func toStorage(_ display: Double, _ dimension: Dimension, imperial: Bool) -> Double {
        guard imperial else { return display }
        switch dimension {
        case .mass: return display * kgPerLb
        case .length: return display * cmPerInch
        case .percent: return display
        }
    }

    /// Accepts "82.5", "82,5" and surrounding spaces. Returns nil for empty, non-numeric or non-finite input.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    /// One decimal, without a trailing ".0".
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }

    static func format(_ stored: Double, _ dimension: Dimension, imperial: Bool) -> String {
        let text = number(toDisplay(stored, dimension, imperial: imperial))
        return dimension == .percent ? "\(text)%" : "\(text) \(displayUnit(dimension, imperial: imperial))"
    }

    static func isPlausible(stored: Double, _ dimension: Dimension) -> Bool {
        switch dimension {
        case .mass: return (20...400).contains(stored)
        case .length: return (5...300).contains(stored)
        case .percent: return (1...75).contains(stored)
        }
    }
}
