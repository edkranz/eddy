import Foundation

enum DecimalInput {
    /// "12.5", "12,5", " 30 " → Double. Empty, invalid or negative → nil.
    static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, let value = Double(t), value.isFinite, value >= 0 else { return nil }
        return value
    }

    static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
}
