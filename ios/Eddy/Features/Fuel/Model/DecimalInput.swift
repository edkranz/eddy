import Foundation

enum DecimalInput {
    /// "12.5", "12,5", " 30 " → Double. Empty, invalid or negative → nil.
    static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, let value = Double(t), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// "12.5", "12": one decimal, the app's fixed "." (`NumberText.short`), for display and as a field's starting
    /// text. `parse` still takes "12,5" from a keypad that offers a comma.
    static func format(_ value: Double) -> String {
        NumberText.short(value, maxFractionDigits: 1)
    }
}
