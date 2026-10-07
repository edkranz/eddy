import SwiftUI
import UIKit

// Grey Ledger typography (spec §5): JetBrains Mono in six static weights, bundled in Shared/Fonts and listed under
// UIAppFonts for the app and the widget extension. Every role scales with Dynamic Type through
// `Font.custom(_:size:relativeTo:)`. JetBrains Mono's figures are all one width, so numbers line up in columns.

/// A bundled JetBrains Mono face, by PostScript name.
enum EddyWeight: String, CaseIterable, Sendable {
    case light = "JetBrainsMono-Light"
    case regular = "JetBrainsMono-Regular"
    case medium = "JetBrainsMono-Medium"
    case semibold = "JetBrainsMono-SemiBold"
    case bold = "JetBrainsMono-Bold"
    case extraBold = "JetBrainsMono-ExtraBold"

    var postScriptName: String { rawValue }
    /// The file in the bundle (Shared/Fonts), as listed under UIAppFonts.
    var fileName: String { rawValue + ".ttf" }

    var uiWeight: UIFont.Weight {
        switch self {
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .extraBold: .heavy
        }
    }
}

/// The type scale (spec §5). Labels are uppercased with `textCase`, never by writing uppercase strings.
enum EddyTextStyle: CaseIterable, Sendable {
    /// Screen titles (Today, Recovery). Replaces `.largeTitle`.
    case display
    /// Plan name. Replaces `.title`, `.title2`, `.title3`.
    case title
    /// Exercise names, GTG program names. Replaces `.headline`.
    case headline
    /// Rationale, list text. Replaces `.body`, `.callout`, `.subheadline`.
    case body
    /// Meta lines in `ink2`. Replaces `.footnote`, `.caption`, `.caption2`.
    case caption
    /// Section headers, field labels ("TODAY'S PLAN").
    case label
    /// Table headers, summary keys, tab labels ("SET  PREVIOUS  KG").
    case micro
    /// Button labels ("[ START ]").
    case button
    /// Set inputs, stats in rows (62.5, 8, @2).
    case data
    /// Summary values (08/22, Quads 52%).
    case stat
    /// The GTG countdown (0:43:51).
    case countdown
    /// The rest timer, guided player and Live Activity countdown (01:24).
    case timer

    var weight: EddyWeight {
        switch self {
        case .display, .timer: .light
        case .title: .medium
        case .headline, .label, .micro: .semibold
        case .body, .caption: .regular
        case .button: .extraBold
        case .data, .stat, .countdown: .bold
        }
    }

    /// Point size at the default Dynamic Type size.
    var size: CGFloat {
        switch self {
        case .display: 34
        case .title: 22
        case .headline: 16
        case .body: 15
        case .caption: 12
        case .label: 11
        case .micro: 9
        case .button: 12
        case .data: 17
        case .stat: 17
        case .countdown: 28
        case .timer: 46
        }
    }

    /// Line height in points (spec §5).
    var leading: CGFloat {
        switch self {
        case .display: 38
        case .title: 27
        case .headline: 21
        case .body: 22
        case .caption: 16
        case .label: 14
        case .micro: 12
        case .button: 16
        case .data: 22
        case .stat: 20
        case .countdown: 28
        case .timer: 46
        }
    }

    /// Letter spacing as a fraction of the size (−0.03 = −3%).
    var trackingFraction: CGFloat {
        switch self {
        case .display: -0.03
        case .title: -0.02
        case .label: 0.14
        case .micro: 0.12
        case .button: 0.10
        case .stat: -0.01
        case .countdown: -0.02
        case .timer: -0.04
        case .headline, .body, .caption, .data: 0
        }
    }

    var tracking: CGFloat { size * trackingFraction }

    var isUppercase: Bool {
        switch self {
        case .label, .micro, .button: true
        default: false
        }
    }

    /// The system text style this role scales with.
    var relativeTo: Font.TextStyle {
        switch self {
        case .display, .timer: .largeTitle
        case .title: .title2
        case .headline: .headline
        case .body, .data: .body
        case .caption, .button: .caption
        case .label, .micro: .caption2
        case .stat: .headline
        case .countdown: .title
        }
    }

    var uiTextStyle: UIFont.TextStyle {
        switch relativeTo {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }

    /// JetBrains Mono's natural line height is about 1.32 × its size; the rest of `leading` becomes line spacing.
    var lineSpacing: CGFloat { max(0, leading - size * 1.32) }
}

extension Font {
    /// A Grey Ledger role in JetBrains Mono, scaled with Dynamic Type. `weight` swaps the face (e.g. a bold caption).
    static func eddy(_ style: EddyTextStyle, weight: EddyWeight? = nil) -> Font {
        .custom((weight ?? style.weight).postScriptName, size: style.size, relativeTo: style.relativeTo)
    }

    /// JetBrains Mono at a fixed size (Live Activity glyphs sized to their block). Does not scale.
    static func eddyFixed(size: CGFloat, weight: EddyWeight = .regular) -> Font {
        .custom(weight.postScriptName, fixedSize: size)
    }

    /// An SF Symbol at a fixed point size (icons, not text).
    static func eddyIcon(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

extension UIFont {
    /// A Grey Ledger role for UIKit (navigation bars, segmented controls), scaled with Dynamic Type: for `typeSize`, or
    /// the app's current text size when nil, and no larger than `maximumPointSize`. Falls back to the system font when
    /// the face is missing.
    static func eddy(_ style: EddyTextStyle, weight: EddyWeight? = nil, maximumPointSize: CGFloat? = nil,
                     typeSize: DynamicTypeSize? = nil) -> UIFont {
        let face = weight ?? style.weight
        let base = UIFont(name: face.postScriptName, size: style.size)
            ?? .systemFont(ofSize: style.size, weight: face.uiWeight)
        let traits = typeSize.map { UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory($0)) }
        // 0 means no maximum.
        return UIFontMetrics(forTextStyle: style.uiTextStyle)
            .scaledFont(for: base, maximumPointSize: maximumPointSize ?? 0, compatibleWith: traits)
    }
}

/// Font, tracking, case and line spacing of a role.
struct EddyTextModifier: ViewModifier {
    let style: EddyTextStyle
    var weight: EddyWeight?

    func body(content: Content) -> some View {
        content
            .font(.eddy(style, weight: weight))
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
            .textCase(style.isUppercase ? .uppercase : nil)
    }
}

extension View {
    /// Sets a Grey Ledger text role: JetBrains Mono at the role's weight and size, with its tracking and case.
    func eddyText(_ style: EddyTextStyle, weight: EddyWeight? = nil) -> some View {
        modifier(EddyTextModifier(style: style, weight: weight))
    }
}

/// Line widths (spec §6, §8).
enum EddyStroke {
    /// The checkbox border, unchecked.
    static let checkbox: CGFloat = 1.25
    /// The checkbox border while pressed.
    static let checkboxPressed: CGFloat = 2
    /// The GTG tick's border.
    static let checkboxLarge: CGFloat = 1.5
    /// The check glyph.
    static let checkMark: CGFloat = 2.6
    /// Button outlines and the rest panel's top rule.
    static let frame: CGFloat = 1
    /// Increase Contrast hairlines.
    static let contrastHairline: CGFloat = 1

    /// The body map's lines, in screen points (divided by points-per-unit so zoom keeps them constant).
    enum BodyMap {
        static let outline: CGFloat = 0.9
        static let details: CGFloat = 0.6
        static let seam: CGFloat = 0.6
        static let selection: CGFloat = 2.5
    }
}

/// Spacing (spec §6).
enum EddyLayout {
    /// Side padding everywhere, the logger included.
    static let gutter: CGFloat = 20
    static let sectionTop: CGFloat = 16
    static let sectionBottom: CGFloat = 18
    /// Between a section's children.
    static let sectionGap: CGFloat = 10
    /// Above and below a row.
    static let rowPad: CGFloat = 9
    /// The smallest tap target.
    static let minTap: CGFloat = 44
    /// Screen edge to a card's edge (cards replace the full-bleed section rules).
    static let cardMargin: CGFloat = 12
    /// A card's edge to its content.
    static let cardPad: CGFloat = 12
    /// Between two cards.
    static let cardGap: CGFloat = 10
}
