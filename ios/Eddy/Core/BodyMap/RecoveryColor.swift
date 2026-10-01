import SwiftUI

/// Recovery % → colour: 0–60 red→amber, 60–90 amber→green, ≥ 90 green.
enum RecoveryColor {
    struct RGB: Equatable, Sendable { var r: Double; var g: Double; var b: Double }

    static let red = RGB(r: 0.898, g: 0.282, b: 0.302)   // #E5484D
    static let amber = RGB(r: 0.961, g: 0.647, b: 0.141) // #F5A524
    static let green = RGB(r: 0.188, g: 0.643, b: 0.424) // #30A46C

    static func rgb(for pct: Double) -> RGB {
        let p = pct.isFinite ? min(max(pct, 0), 100) : 0
        if p >= 90 { return green }
        if p <= 60 { return mix(red, amber, p / 60) }
        return mix(amber, green, (p - 60) / 30)
    }

    static func color(for pct: Double) -> Color {
        let c = rgb(for: pct)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    static func label(for pct: Double) -> String {
        pct >= 90 ? "Ready" : pct >= 70 ? "Recovering" : "Fatigued"
    }

    static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        RGB(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
    }
}
