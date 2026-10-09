import Foundation

enum NumberText {
    /// Every decimal Eddy prints, by one rule: rounded half away from zero to at most `maxFractionDigits`, trailing
    /// zeros dropped, a "." for the point and no grouping whatever the device's region. 3.0 → "3", 1.5 → "1.5",
    /// 0.25 → "0.25", 102.50 → "102.5", 12345.6 → "12345.6". The fixed form is the ledger's look (monospace columns of
    /// figures), and it keeps a figure the same in a list, its detail and its text field; fields still accept "12,5"
    /// (`DecimalInput.parse`, `MeasureUnits.parse`, `NumericField.parse`). Negative zero reads "0"; NaN and infinity
    /// read "0" too (the `Int(safely:)` rule: such a number is noise, never a value to show).
    /// The one decimal formatter: there are no per-feature copies; a weight, a measurement or grams pass
    /// `maxFractionDigits: 1`.
    static func short(_ v: Double, maxFractionDigits: Int = 2) -> String {
        guard v.isFinite else { return "0" }
        let digits = min(max(maxFractionDigits, 0), 6)
        let scale = pow(10, Double(digits))
        // Round first (half away from zero: 0.25 → "0.3" at one digit), then print exactly that many digits. Past 1e15
        // a double has no fraction left to round (and scaling could overflow).
        let rounded = abs(v) < 1e15 ? (v * scale).rounded(.toNearestOrAwayFromZero) / scale : v
        var s = String(format: "%.\(digits)f", rounded)
        if digits > 0 {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }
}
