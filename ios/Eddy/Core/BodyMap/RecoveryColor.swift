import Foundation
import SwiftUI

/// Recovery % → colour: 0–60 low→mid, 60–90 mid→high, ≥ 90 high. The ramp is blended in OKLCH (perceptually uniform
/// lightness, chroma and hue), so in-between values stay as vivid as the stops instead of turning muddy brown/olive as
/// a plain sRGB mix does. The stops are the theme's `recoveryLow`, `recoveryMid` and `recoveryHigh` (Grey Ledger §8);
/// without a palette the Light theme's stops are used.
enum RecoveryColor {
    typealias RGB = EddyRGB

    /// The ramp when no palette is given: the Light theme's stops.
    static let defaultStops = EddyPalette.light.recovery

    static var red: RGB { defaultStops.low }
    static var amber: RGB { defaultStops.mid }
    static var green: RGB { defaultStops.high }

    static func rgb(for pct: Double, stops: RecoveryStops = RecoveryColor.defaultStops) -> RGB {
        let p = pct.isFinite ? min(max(pct, 0), 100) : 0
        switch p {
        case 90...: return stops.high
        case 60: return stops.mid
        case 0: return stops.low
        case ..<60: return OKLab.mix(OKLab(stops.low), OKLab(stops.mid), p / 60).rgb
        default:
            // Lightness eases in (t²) so the yellow-greens stay fresh rather than olive.
            let t = (p - 60) / 30
            return OKLab.mix(OKLab(stops.mid), OKLab(stops.high), t, lightness: t * t).rgb
        }
    }

    static func color(for pct: Double, stops: RecoveryStops = RecoveryColor.defaultStops) -> Color {
        rgb(for: pct, stops: stops).color
    }

    static func cgColor(for pct: Double, alpha: Double = 1, stops: RecoveryStops = RecoveryColor.defaultStops) -> CGColor {
        rgb(for: pct, stops: stops).cgColor(alpha: alpha)
    }

    static func label(for pct: Double) -> String {
        pct >= 90 ? "Ready" : pct >= 70 ? "Recovering" : "Fatigued"
    }

    /// Björn Ottosson's OKLab, from and to gamma-encoded sRGB.
    struct OKLab: Equatable, Sendable {
        var l: Double
        var a: Double
        var b: Double

        init(l: Double, a: Double, b: Double) {
            self.l = l; self.a = a; self.b = b
        }

        init(_ c: RGB) {
            let r = Self.linear(c.r), g = Self.linear(c.g), bl = Self.linear(c.b)
            let lms = (cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl),
                       cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl),
                       cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl))
            l = 0.2104542553 * lms.0 + 0.7936177850 * lms.1 - 0.0040720468 * lms.2
            a = 1.9779984951 * lms.0 - 2.4285922050 * lms.1 + 0.4505937099 * lms.2
            b = 0.0259040371 * lms.0 + 0.7827717662 * lms.1 - 0.8086757660 * lms.2
        }

        var chroma: Double { (a * a + b * b).squareRoot() }

        var rgb: RGB {
            let l_ = l + 0.3963377774 * a + 0.2158037573 * b
            let m_ = l - 0.1055613458 * a - 0.0638541728 * b
            let s_ = l - 0.0894841775 * a - 1.2914855480 * b
            let (L, M, S) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
            return RGB(r: Self.encoded(4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S),
                       g: Self.encoded(-1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S),
                       b: Self.encoded(-0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S))
        }

        var hue: Double { atan2(b, a) }

        /// Interpolates lightness, chroma and hue (the shorter way round), i.e. in OKLCH.
        /// `lightness` overrides the lightness fraction (defaults to `t`).
        static func mix(_ x: OKLab, _ y: OKLab, _ t: Double, lightness: Double? = nil) -> OKLab {
            var dh = y.hue - x.hue
            if dh > .pi { dh -= 2 * .pi } else if dh < -.pi { dh += 2 * .pi }
            let h = x.hue + dh * t
            let c = x.chroma + (y.chroma - x.chroma) * t
            return OKLab(l: x.l + (y.l - x.l) * (lightness ?? t), a: c * cos(h), b: c * sin(h))
        }

        private static func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }

        private static func encoded(_ v: Double) -> Double {
            let c = min(max(v, 0), 1)
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
    }
}

extension EddyPalette {
    /// This theme's recovery ramp colour for a recovery %.
    func recoveryColor(for pct: Double) -> Color {
        RecoveryColor.color(for: pct, stops: recovery)
    }

    func recoveryRGB(for pct: Double) -> EddyRGB {
        RecoveryColor.rgb(for: pct, stops: recovery)
    }
}
