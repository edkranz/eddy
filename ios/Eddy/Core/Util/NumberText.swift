import Foundation

enum NumberText {
    /// Locale-independent short number: 3.0 → "3", 1.5 → "1.5", 0.25 → "0.25", 102.50 → "102.5".
    static func short(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }
}
