import SwiftUI
import UIKit

// Grey Ledger design tokens (docs/superpowers/specs/2026-10-06-redesign-design.md §2–3). Compiled into the app and the
// widget extension (Live Activities), so this file only uses API available to both.

/// An exact sRGB colour, so tokens can be compared, turned into `CGColor`s and checked for contrast in tests.
struct EddyRGB: Equatable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// `0xRRGGBB`.
    init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    var hex: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    func cgColor(alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    /// WCAG 2 relative luminance.
    var luminance: Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    /// WCAG 2 contrast ratio, 1…21.
    func contrast(with other: EddyRGB) -> Double {
        let (hi, lo) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (hi + 0.05) / (lo + 0.05)
    }
}

extension Color {
    /// An sRGB colour from `0xRRGGBB`.
    init(hex: UInt32) {
        self = EddyRGB(hex: hex).color
    }
}

/// The recovery ramp's three stops (0% fatigued, 60% recovering, 90%+ ready). `RecoveryColor` mixes between them.
struct RecoveryStops: Equatable, Sendable {
    var low: EddyRGB
    var mid: EddyRGB
    var high: EddyRGB
}

/// The three papers. `EddyAppearance.system` resolves to `.light` or `.dark`.
enum EddyTheme: String, CaseIterable, Sendable {
    case book, light, dark
}

/// One theme's colours (spec §3). Every colour Eddy draws comes from here; hue only appears in `recovery` (intensity)
/// and `check` (a ticked checkbox).
struct EddyPalette: Equatable, Sendable {
    struct Tokens: Equatable, Sendable {
        var paper: EddyRGB
        var ink: EddyRGB
        var ink2: EddyRGB
        var muted: EddyRGB
        var rule: EddyRGB
        var hairline: EddyRGB
        var dotted: EddyRGB
        var cell: EddyRGB
        var check: EddyRGB
        var checkMark: EddyRGB
        var recovery: RecoveryStops
        /// Depth (the "Ledger depth" pass): the lighter sheet cards and tiles sit on, its 1 px edge and the 1 px
        /// "print" edge under it, the soft drop shadow, the offset shadows of pressable keys and the faces drawn on an
        /// inverse block.
        var depth: Depth
    }

    /// The depth tokens of one theme. Dark cards are lighter than the paper and lean on their edge, not a shadow.
    struct Depth: Equatable, Sendable {
        /// The card and tile surface; also the tab bar's sheet.
        var card: EddyRGB
        /// A tray: a card that holds cards (a superset holding its exercises' cards). A step deeper than the paper on
        /// Book and Light; on Dark a step lighter than the card (a deeper tray would vanish into the near-black paper).
        /// Either way the tray stands off the paper and the cards on it stand off the tray.
        var tray: EddyRGB
        /// The card's 1 pt edge.
        var cardEdge: EddyRGB
        /// The 1 pt print edge under a card (its bottom, offset 1 pt).
        var cardPrint: EddyRGB
        /// The soft drop shadow's colour and opacity.
        var shadow: EddyRGB
        var shadowOpacity: Double
        /// The hard offset shadow under a primary (ink) key.
        var keyShadow: EddyRGB
        /// A secondary key's border and its offset shadow; the empty checkbox's too.
        var keyEdge: EddyRGB
        /// An input's face (the set table's weight and reps).
        var field: EddyRGB
        /// Text and marks on an inverse block (the current set, the rest card, active tabs).
        var inverseText: EddyRGB
        /// A key or field face drawn on an inverse block.
        var inverseRaised: EddyRGB
        /// The offset shadow of a key on an inverse block.
        var inverseKeyShadow: EddyRGB
        /// The offset shadow under a ticked checkbox.
        var checkShadow: EddyRGB
    }

    let theme: EddyTheme
    let tokens: Tokens
    /// iOS Increase Contrast (§6): hairlines become `ink2` and `ink2` text moves to `ink` here; components draw dotted
    /// rules solid and hairlines 1 pt.
    var increasedContrast: Bool

    init(theme: EddyTheme, tokens: Tokens, increasedContrast: Bool = false) {
        self.theme = theme
        self.tokens = tokens
        self.increasedContrast = increasedContrast
    }

    /// The iOS colour scheme this palette is drawn for (Book is a light paper).
    var colorScheme: ColorScheme { theme == .dark ? .dark : .light }

    /// Screen background, one step deeper than the cards on it.
    var paper: Color { tokens.paper.color }
    /// Primary text and icons, inverse block fill.
    var ink: Color { tokens.ink.color }
    /// Secondary text; the unchecked checkbox border. `ink` under Increase Contrast.
    var ink2: Color { resolved(.ink2).color }
    /// Disabled and decorative marks only, never text.
    var muted: Color { tokens.muted.color }
    /// Section hairline, full bleed.
    var rule: Color { tokens.rule.color }
    /// Row hairline inside a section; the body map's inactive parts. `ink2` under Increase Contrast.
    var hairline: Color { resolved(.hairline).color }
    /// Dotted dividers inside summary grids.
    var dotted: Color { tokens.dotted.color }
    /// Empty gauge cell; pressed checkbox fill; body map silhouette.
    var cell: Color { tokens.cell.color }
    /// Primary button, active tab and segment, current set, status tag (= ink).
    var inverseBg: Color { ink }
    /// Text on inverse: the card sheet on Book and Light, the paper on Dark (the darkest surface either way).
    var inverseFg: Color { tokens.depth.inverseText.color }
    /// Checked checkbox fill.
    var check: Color { tokens.check.color }
    /// The check glyph on `check`.
    var checkMark: Color { tokens.checkMark.color }
    var recovery: RecoveryStops { tokens.recovery }
    var recoveryLow: Color { tokens.recovery.low.color }
    var recoveryMid: Color { tokens.recovery.mid.color }
    var recoveryHigh: Color { tokens.recovery.high.color }
    /// The card and tile sheet.
    var card: Color { tokens.depth.card.color }
    /// A tray: a card that holds cards (a superset holding its exercises' cards).
    var tray: Color { tokens.depth.tray.color }
    /// The card's edge; `ink2` under Increase Contrast.
    var cardEdge: Color { resolved(.cardEdge).color }
    /// The print edge under a card; `ink2` under Increase Contrast.
    var cardPrint: Color { resolved(.cardPrint).color }
    /// The soft drop shadow (colour with its opacity).
    var cardShadow: Color { tokens.depth.shadow.color.opacity(tokens.depth.shadowOpacity) }
    /// The stronger shadow of what floats over the page (the rest card, the PR toast).
    var floatingShadow: Color { tokens.depth.shadow.color.opacity(min(1, tokens.depth.shadowOpacity * 3.5)) }
    var keyShadow: Color { tokens.depth.keyShadow.color }
    var keyEdge: Color { tokens.depth.keyEdge.color }
    var field: Color { tokens.depth.field.color }
    var inverseRaised: Color { tokens.depth.inverseRaised.color }
    var inverseKeyShadow: Color { tokens.depth.inverseKeyShadow.color }
    var checkShadow: Color { tokens.depth.checkShadow.color }

    /// A token as the palette draws it (Increase Contrast applied).
    func resolved(_ role: EddyToken.Role) -> EddyRGB {
        switch role {
        case .paper: tokens.paper
        case .inverseFg: tokens.depth.inverseText
        case .ink, .inverseBg: tokens.ink
        case .ink2: increasedContrast ? tokens.ink : tokens.ink2
        case .muted: tokens.muted
        case .rule: tokens.rule
        case .hairline: increasedContrast ? tokens.ink2 : tokens.hairline
        case .dotted: tokens.dotted
        case .cell: tokens.cell
        case .check: tokens.check
        case .checkMark: tokens.checkMark
        case .recoveryLow: tokens.recovery.low
        case .recoveryMid: tokens.recovery.mid
        case .recoveryHigh: tokens.recovery.high
        case .card: tokens.depth.card
        case .tray: tokens.depth.tray
        case .cardEdge: increasedContrast ? tokens.ink2 : tokens.depth.cardEdge
        case .cardPrint: increasedContrast ? tokens.ink2 : tokens.depth.cardPrint
        case .keyShadow: tokens.depth.keyShadow
        case .keyEdge: tokens.depth.keyEdge
        case .field: tokens.depth.field
        case .inverseRaised: tokens.depth.inverseRaised
        }
    }

    func color(_ role: EddyToken.Role) -> Color { resolved(role).color }

    func withIncreasedContrast(_ on: Bool) -> EddyPalette {
        EddyPalette(theme: theme, tokens: tokens, increasedContrast: on)
    }

    static func forTheme(_ theme: EddyTheme) -> EddyPalette {
        switch theme {
        case .book: .book
        case .light: .light
        case .dark: .dark
        }
    }

    /// Warm off-white paper, brown-black ink. The default.
    static let book = EddyPalette(theme: .book, tokens: Tokens(
        paper: EddyRGB(hex: 0xE8DFCC), ink: EddyRGB(hex: 0x2A2018), ink2: EddyRGB(hex: 0x65584A),
        muted: EddyRGB(hex: 0xA39684), rule: EddyRGB(hex: 0x2A2018), hairline: EddyRGB(hex: 0xDDD2BE),
        dotted: EddyRGB(hex: 0x8F806D), cell: EddyRGB(hex: 0xE4D9C5),
        check: EddyRGB(hex: 0x357A42), checkMark: EddyRGB(hex: 0xFFFDF7),
        recovery: RecoveryStops(low: EddyRGB(hex: 0xA9452F), mid: EddyRGB(hex: 0x8F650D), high: EddyRGB(hex: 0x3F7444)),
        depth: Depth(card: EddyRGB(hex: 0xF8F3E7), tray: EddyRGB(hex: 0xDCD2BD),
                     cardEdge: EddyRGB(hex: 0xDCD0BA), cardPrint: EddyRGB(hex: 0xCDBFA6),
                     shadow: EddyRGB(hex: 0x2A2018), shadowOpacity: 0.09, keyShadow: EddyRGB(hex: 0x8F806D),
                     keyEdge: EddyRGB(hex: 0x2A2018), field: EddyRGB(hex: 0xEFE6D4), inverseText: EddyRGB(hex: 0xF8F3E7),
                     inverseRaised: EddyRGB(hex: 0x3A2F25), inverseKeyShadow: EddyRGB(hex: 0x000000),
                     checkShadow: EddyRGB(hex: 0x1F4A27))))

    /// Cool grey paper.
    static let light = EddyPalette(theme: .light, tokens: Tokens(
        paper: EddyRGB(hex: 0xE1E3E3), ink: EddyRGB(hex: 0x111213), ink2: EddyRGB(hex: 0x4F5356),
        muted: EddyRGB(hex: 0x8E9294), rule: EddyRGB(hex: 0x111213), hairline: EddyRGB(hex: 0xCDD0D1),
        dotted: EddyRGB(hex: 0x7C8083), cell: EddyRGB(hex: 0xD6D8D9),
        check: EddyRGB(hex: 0x2A7D4B), checkMark: EddyRGB(hex: 0xFFFFFF),
        recovery: RecoveryStops(low: EddyRGB(hex: 0xB03F35), mid: EddyRGB(hex: 0x946A0B), high: EddyRGB(hex: 0x2F7650)),
        depth: Depth(card: EddyRGB(hex: 0xF6F7F7), tray: EddyRGB(hex: 0xD3D6D7),
                     cardEdge: EddyRGB(hex: 0xD3D6D7), cardPrint: EddyRGB(hex: 0xC3C7C9),
                     shadow: EddyRGB(hex: 0x111213), shadowOpacity: 0.08, keyShadow: EddyRGB(hex: 0x7C8083),
                     keyEdge: EddyRGB(hex: 0x111213), field: EddyRGB(hex: 0xECEDEE), inverseText: EddyRGB(hex: 0xF6F7F7),
                     inverseRaised: EddyRGB(hex: 0x2A2C2E), inverseKeyShadow: EddyRGB(hex: 0x000000),
                     checkShadow: EddyRGB(hex: 0x1A4F30))))

    /// Near-black paper, cool grey ink. Its `rule` is `ink2` so full-bleed hairlines don't glare. Cards are lighter
    /// than the paper and drawn mostly by their edge; keys print a grey offset (black would vanish).
    static let dark = EddyPalette(theme: .dark, tokens: Tokens(
        paper: EddyRGB(hex: 0x0C0D0E), ink: EddyRGB(hex: 0xE4E6E6), ink2: EddyRGB(hex: 0x9DA2A5),
        muted: EddyRGB(hex: 0x5A5F62), rule: EddyRGB(hex: 0x9DA2A5), hairline: EddyRGB(hex: 0x2B2E31),
        dotted: EddyRGB(hex: 0x6B7074), cell: EddyRGB(hex: 0x26292C),
        check: EddyRGB(hex: 0x288853), checkMark: EddyRGB(hex: 0xFFFFFF),
        recovery: RecoveryStops(low: EddyRGB(hex: 0xE0715F), mid: EddyRGB(hex: 0xD6A548), high: EddyRGB(hex: 0x5DB386)),
        depth: Depth(card: EddyRGB(hex: 0x18191B), tray: EddyRGB(hex: 0x222427),
                     cardEdge: EddyRGB(hex: 0x2E3134), cardPrint: EddyRGB(hex: 0x000000),
                     shadow: EddyRGB(hex: 0x000000), shadowOpacity: 0.45, keyShadow: EddyRGB(hex: 0x6B7074),
                     keyEdge: EddyRGB(hex: 0x9DA2A5), field: EddyRGB(hex: 0x202225), inverseText: EddyRGB(hex: 0x0C0D0E),
                     inverseRaised: EddyRGB(hex: 0xC9CCCD), inverseKeyShadow: EddyRGB(hex: 0x6B7074),
                     checkShadow: EddyRGB(hex: 0x14432A))))
}

/// Settings → Appearance (spec §2). Stored on this iPhone only under `eddy.appearance`; a missing or unknown value is
/// Book.
enum EddyAppearance: String, CaseIterable, Identifiable, Sendable {
    case book, light, dark, system

    static let storageKey = "eddy.appearance"
    static let defaultValue: EddyAppearance = .book
    /// UI tests and screenshots: `-eddy-appearance dark`.
    static let launchArgument = "-eddy-appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .book: "Book"
        case .light: "Light"
        case .dark: "Dark"
        case .system: "System"
        }
    }

    var detail: String {
        switch self {
        case .book: "Warm off-white paper, brown-black ink"
        case .light: "Cool grey paper"
        case .dark: "Near-black paper"
        case .system: "Light or Dark, following iOS"
        }
    }

    /// The colour scheme the app forces: Book and Light are light (system sheets and keyboards too), Dark is dark,
    /// System follows iOS (nil).
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .book, .light: .light
        case .dark: .dark
        case .system: nil
        }
    }

    /// The paper for this choice; `system` follows `systemScheme`.
    func theme(systemScheme: ColorScheme) -> EddyTheme {
        switch self {
        case .book: .book
        case .light: .light
        case .dark: .dark
        case .system: systemScheme == .dark ? .dark : .light
        }
    }

    func palette(systemScheme: ColorScheme, increasedContrast: Bool = false) -> EddyPalette {
        EddyPalette.forTheme(theme(systemScheme: systemScheme)).withIncreasedContrast(increasedContrast)
    }

    /// A stored raw value, or Book when there is none (an existing install) or it is unknown.
    static func resolve(_ raw: String?) -> EddyAppearance {
        raw.flatMap(EddyAppearance.init(rawValue:)) ?? defaultValue
    }

    static func stored(in defaults: UserDefaults) -> EddyAppearance {
        resolve(defaults.string(forKey: storageKey))
    }

    /// `-eddy-appearance <book|light|dark|system>` among the launch arguments, if any.
    static func launchOverride(_ arguments: [String]) -> EddyAppearance? {
        guard let i = arguments.firstIndex(of: launchArgument), i + 1 < arguments.count else { return nil }
        return EddyAppearance(rawValue: arguments[i + 1])
    }
}

/// The appearance shared with the widget extension through the App Group, so Live Activities can draw Book on the lock
/// screen. Free (Personal Team) builds have no App Group: nothing is shared and Live Activities follow the lock
/// screen's light or dark look.
enum EddySharedAppearance {
    static let appGroup = "group.au.eddy.app"

    /// The App Group's defaults, or nil when this build is not entitled to the group. Cheap to call from a view's body:
    /// the container lookup runs once per process (the entitlement can't change while it runs).
    static func groupDefaults() -> UserDefaults? {
        isEntitled ? UserDefaults(suiteName: appGroup) : nil
    }

    private static let isEntitled =
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil

    /// Writes the choice; true when it changed what was shared.
    @discardableResult
    static func publish(_ appearance: EddyAppearance, to defaults: UserDefaults?) -> Bool {
        guard let defaults, defaults.string(forKey: EddyAppearance.storageKey) != appearance.rawValue else { return false }
        defaults.set(appearance.rawValue, forKey: EddyAppearance.storageKey)
        return true
    }

    /// What the app shared, or nil when nothing was (free signing, or the app never ran this version).
    static func read(from defaults: UserDefaults?) -> EddyAppearance? {
        defaults?.string(forKey: EddyAppearance.storageKey).flatMap(EddyAppearance.init(rawValue:))
    }

    /// The Live Activity's palette: the shared choice when there is one (Book stays Book on a dark lock screen),
    /// otherwise the lock screen's light or dark look.
    static func liveActivityPalette(shared: EddyAppearance?, lockScreen: ColorScheme) -> EddyPalette {
        (shared ?? .system).palette(systemScheme: lockScreen)
    }
}

extension EnvironmentValues {
    /// The resolved theme, injected by the app's root (`EddyThemeRoot`) and by each Live Activity.
    @Entry var eddyPalette: EddyPalette = .book
}

/// A palette token as a `ShapeStyle` that reads the environment's palette, so views can write
/// `.foregroundStyle(.ink2)` or `.fill(.cell)` without looking the palette up themselves.
struct EddyToken: ShapeStyle {
    enum Role: Hashable, Sendable {
        case paper, ink, ink2, muted, rule, hairline, dotted, cell, inverseBg, inverseFg, check, checkMark
        case recoveryLow, recoveryMid, recoveryHigh
        case card, tray, cardEdge, cardPrint, keyShadow, keyEdge, field, inverseRaised
    }

    let role: Role

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.eddyPalette.color(role)
    }
}

extension ShapeStyle where Self == EddyToken {
    static var paper: EddyToken { EddyToken(role: .paper) }
    static var ink: EddyToken { EddyToken(role: .ink) }
    static var ink2: EddyToken { EddyToken(role: .ink2) }
    static var muted: EddyToken { EddyToken(role: .muted) }
    static var rule: EddyToken { EddyToken(role: .rule) }
    static var hairline: EddyToken { EddyToken(role: .hairline) }
    static var dotted: EddyToken { EddyToken(role: .dotted) }
    static var cell: EddyToken { EddyToken(role: .cell) }
    static var inverseBg: EddyToken { EddyToken(role: .inverseBg) }
    static var inverseFg: EddyToken { EddyToken(role: .inverseFg) }
    static var check: EddyToken { EddyToken(role: .check) }
    static var checkMark: EddyToken { EddyToken(role: .checkMark) }
    static var card: EddyToken { EddyToken(role: .card) }
    static var tray: EddyToken { EddyToken(role: .tray) }
    static var cardEdge: EddyToken { EddyToken(role: .cardEdge) }
}
