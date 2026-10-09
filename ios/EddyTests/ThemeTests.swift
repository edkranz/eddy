import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Eddy

/// Grey Ledger (docs/superpowers/specs/2026-10-06-redesign-design.md): Settings → Appearance, the token table, contrast,
/// the per-theme recovery ramp and what the widget extension reads.
struct AppearanceTests {
    @Test func bookIsTheDefaultForNewAndExistingInstalls() {
        #expect(EddyAppearance.defaultValue == .book)
        #expect(EddyAppearance.resolve(nil) == .book)
        #expect(EddyAppearance.resolve("sepia") == .book)
        #expect(EddyAppearance.allCases == [.book, .light, .dark, .system])
    }

    @Test func storedChoicePersistsUnderItsKey() throws {
        let suite = "eddy.tests.appearance.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(EddyAppearance.storageKey == "eddy.appearance")
        #expect(EddyAppearance.stored(in: defaults) == .book)
        for choice in EddyAppearance.allCases {
            defaults.set(choice.rawValue, forKey: EddyAppearance.storageKey)
            #expect(EddyAppearance.stored(in: defaults) == choice)
        }
    }

    @Test func forcedColourSchemes() {
        #expect(EddyAppearance.book.preferredColorScheme == .light)
        #expect(EddyAppearance.light.preferredColorScheme == .light)
        #expect(EddyAppearance.dark.preferredColorScheme == .dark)
        #expect(EddyAppearance.system.preferredColorScheme == nil)
    }

    @Test func paletteResolution() {
        for scheme in [ColorScheme.light, .dark] {
            #expect(EddyAppearance.book.palette(systemScheme: scheme) == .book)
            #expect(EddyAppearance.light.palette(systemScheme: scheme) == .light)
            #expect(EddyAppearance.dark.palette(systemScheme: scheme) == .dark)
        }
        #expect(EddyAppearance.system.palette(systemScheme: .light) == .light)
        #expect(EddyAppearance.system.palette(systemScheme: .dark) == .dark)
        #expect(EddyPalette.book.colorScheme == .light)
        #expect(EddyPalette.dark.colorScheme == .dark)
    }

    @Test func launchArgumentPicksATheme() {
        #expect(EddyAppearance.launchOverride(["-eddy-ui-testing", "-eddy-appearance", "dark"]) == .dark)
        #expect(EddyAppearance.launchOverride(["-eddy-appearance"]) == nil)
        #expect(EddyAppearance.launchOverride(["-eddy-appearance", "neon"]) == nil)
    }

    /// The App Group handoff: Book stays Book on a dark lock screen; nothing shared (free signing) follows the lock
    /// screen.
    @Test func liveActivitiesReadTheSharedChoice() throws {
        let suite = "eddy.tests.group.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(EddySharedAppearance.read(from: defaults) == nil)
        #expect(EddySharedAppearance.read(from: nil) == nil)
        EddySharedAppearance.publish(.book, to: defaults)
        #expect(EddySharedAppearance.read(from: defaults) == .book)
        #expect(EddySharedAppearance.liveActivityPalette(shared: .book, lockScreen: .dark) == .book)
        #expect(EddySharedAppearance.liveActivityPalette(shared: .system, lockScreen: .dark) == .dark)
        #expect(EddySharedAppearance.liveActivityPalette(shared: nil, lockScreen: .light) == .light)
        #expect(EddySharedAppearance.liveActivityPalette(shared: nil, lockScreen: .dark) == .dark)
    }
}

struct PaletteTokenTests {
    /// The spec's token table (§3, with §14's deeper papers), exactly.
    @Test func tokensMatchTheSpec() {
        let book = EddyPalette.book.tokens
        #expect(book.paper.hex == 0xE8DFCC && book.ink.hex == 0x2A2018 && book.ink2.hex == 0x65584A)
        #expect(book.muted.hex == 0xA39684 && book.rule.hex == 0x2A2018 && book.hairline.hex == 0xDDD2BE)
        #expect(book.dotted.hex == 0x8F806D && book.cell.hex == 0xE4D9C5)
        #expect(book.check.hex == 0x357A42 && book.checkMark.hex == 0xFFFDF7)
        #expect(book.recovery.low.hex == 0xA9452F && book.recovery.mid.hex == 0x8F650D && book.recovery.high.hex == 0x3F7444)

        let light = EddyPalette.light.tokens
        #expect(light.paper.hex == 0xE1E3E3 && light.ink.hex == 0x111213 && light.ink2.hex == 0x4F5356)
        #expect(light.muted.hex == 0x8E9294 && light.rule.hex == 0x111213 && light.hairline.hex == 0xCDD0D1)
        #expect(light.dotted.hex == 0x7C8083 && light.cell.hex == 0xD6D8D9)
        #expect(light.check.hex == 0x2A7D4B && light.checkMark.hex == 0xFFFFFF)
        #expect(light.recovery.low.hex == 0xB03F35 && light.recovery.mid.hex == 0x946A0B && light.recovery.high.hex == 0x2F7650)

        let dark = EddyPalette.dark.tokens
        #expect(dark.paper.hex == 0x0C0D0E && dark.ink.hex == 0xE4E6E6 && dark.ink2.hex == 0x9DA2A5)
        #expect(dark.muted.hex == 0x5A5F62 && dark.rule.hex == 0x9DA2A5 && dark.hairline.hex == 0x2B2E31)
        #expect(dark.dotted.hex == 0x6B7074 && dark.cell.hex == 0x26292C)
        #expect(dark.check.hex == 0x288853 && dark.checkMark.hex == 0xFFFFFF)
        #expect(dark.recovery.low.hex == 0xE0715F && dark.recovery.mid.hex == 0xD6A548 && dark.recovery.high.hex == 0x5DB386)
    }

    /// AA text (4.5:1) for ink, ink2 and text on inverse; 3:1 for graphics (§3, §12).
    @Test func contrastPassesInEveryTheme() {
        for palette in [EddyPalette.book, .light, .dark] {
            let t = palette.tokens
            #expect(t.ink.contrast(with: t.paper) >= 7)
            #expect(t.ink2.contrast(with: t.paper) >= 4.5)
            #expect(t.depth.inverseText.contrast(with: t.ink) >= 4.5)   // inverseFg on inverseBg
            // Dotted rules are drawn inside cards (Ledger depth).
            #expect(t.dotted.contrast(with: t.depth.card) >= 3)
            #expect(t.check.contrast(with: t.paper) >= 3)
            #expect(t.checkMark.contrast(with: t.check) >= 4.3)
            for stop in [t.recovery.low, t.recovery.mid, t.recovery.high] {
                #expect(stop.contrast(with: t.paper) >= 3)
                #expect(stop.contrast(with: t.cell) >= 3)
            }
        }
    }

    /// Inverse is ink with the lightest sheet on Book and Light (the card), the darkest on Dark (the paper).
    @Test func inverseIsInkAndTheSheet() {
        for palette in [EddyPalette.book, .light, .dark] {
            #expect(palette.resolved(.inverseBg) == palette.tokens.ink)
            #expect(palette.resolved(.inverseFg) == palette.tokens.depth.inverseText)
        }
        #expect(EddyPalette.book.tokens.depth.inverseText == EddyPalette.book.tokens.depth.card)
        #expect(EddyPalette.light.tokens.depth.inverseText == EddyPalette.light.tokens.depth.card)
        #expect(EddyPalette.dark.tokens.depth.inverseText == EddyPalette.dark.tokens.paper)
    }

    /// Increase Contrast (§6): ink2 text moves to ink, hairlines become ink2.
    @Test func increasedContrastStrengthensSecondaryTextAndHairlines() {
        for base in [EddyPalette.book, .light, .dark] {
            let palette = base.withIncreasedContrast(true)
            #expect(palette.resolved(.ink2) == base.tokens.ink)
            #expect(palette.resolved(.hairline) == base.tokens.ink2)
            #expect(palette.resolved(.paper) == base.tokens.paper)
            #expect(base.resolved(.ink2) == base.tokens.ink2)
        }
    }

    @Test func hexRoundTrips() {
        #expect(EddyRGB(hex: 0x357A42).hex == 0x357A42)
        #expect(EddyRGB(hex: 0xFFFFFF).contrast(with: EddyRGB(hex: 0x000000)) > 20.9)
    }
}

/// Ledger depth (§14): every theme defines a card sheet, its edges, a shadow and the key shadows; text stays AA on
/// every surface it is drawn on.
struct DepthTokenTests {
    private let themes = [EddyPalette.book, .light, .dark]

    @Test func everyThemeDefinesItsDepth() {
        for palette in themes {
            let d = palette.tokens.depth
            #expect(d.card != palette.tokens.paper, "\(palette.theme): the card must differ from the paper")
            #expect(d.cardEdge != d.card && d.cardPrint != d.card)
            #expect(d.shadowOpacity > 0 && d.shadowOpacity <= 0.5)
            #expect(d.keyShadow != palette.tokens.ink, "\(palette.theme): a primary key's shadow must show under ink")
            #expect(d.checkShadow != palette.tokens.check)
            #expect(d.inverseRaised != palette.tokens.ink)
        }
    }

    /// The paper sits one step deeper than the card: lighter cards on Book and Light, and on Dark too (dark cards
    /// lift by being lighter than the near-black paper).
    @Test func cardsAreLighterThanThePaper() {
        for palette in themes {
            #expect(palette.tokens.depth.card.luminance > palette.tokens.paper.luminance, "\(palette.theme)")
        }
        // Book and Light papers went one step deeper than the first Grey Ledger papers.
        #expect(EddyPalette.book.tokens.paper.luminance < EddyRGB(hex: 0xF3ECDD).luminance)
        #expect(EddyPalette.light.tokens.paper.luminance < EddyRGB(hex: 0xEBECEC).luminance)
        #expect(EddyPalette.dark.tokens.paper.luminance < EddyRGB(hex: 0x101112).luminance)
    }

    /// AA (4.5:1) for text on the card, on key faces (`cell`), in fields and on inverse keys and fields.
    @Test func textOnEverySurfacePassesAA() {
        for palette in themes {
            let t = palette.tokens, d = t.depth
            for surface in [d.card, t.cell, d.field, t.paper] {
                #expect(t.ink.contrast(with: surface) >= 7, "\(palette.theme) ink on \(surface.hex)")
                #expect(t.ink2.contrast(with: surface) >= 4.5, "\(palette.theme) ink2 on \(surface.hex)")
            }
            #expect(d.inverseText.contrast(with: d.inverseRaised) >= 4.5, "\(palette.theme) text on raised inverse")
            #expect(t.ink.contrast(with: d.inverseText) >= 4.5, "\(palette.theme) primary key on an inverse block")
            #expect(t.checkMark.contrast(with: t.check) >= 4.3)
            // The status tag's DONE: check-mark text on the green.
            #expect(t.check.contrast(with: d.card) >= 3, "\(palette.theme) green tag and ticked box on a card")
        }
    }

    /// Edges and key shadows read as graphics (3:1) where they carry meaning: a secondary key's border on its card,
    /// the primary key against the card.
    @Test func keysStandOutOnCards() {
        for palette in themes {
            let t = palette.tokens, d = t.depth
            #expect(d.keyEdge.contrast(with: d.card) >= 3, "\(palette.theme) key border on a card")
            #expect(t.ink.contrast(with: d.card) >= 3, "\(palette.theme) primary key on a card")
        }
    }

    /// Increase Contrast: the card's edge becomes `ink2` and the print edge `ink2`; the fill stays.
    @Test func increasedContrastStrengthensEdges() {
        for base in themes {
            let palette = base.withIncreasedContrast(true)
            #expect(palette.resolved(.cardEdge) == base.tokens.ink2)
            #expect(palette.resolved(.cardPrint) == base.tokens.ink2)
            #expect(palette.resolved(.card) == base.tokens.depth.card)
            #expect(base.resolved(.cardEdge) == base.tokens.depth.cardEdge)
            #expect(palette.resolved(.cardEdge).contrast(with: base.tokens.depth.card) >= 3)
        }
    }
}

/// A key's press: the face drops onto its shadow; Reduce Motion darkens it instead; disabled keys are flat.
@MainActor
struct KeyPressTests {
    @Test func pressedFaceDropsOntoItsShadow() {
        #expect(EddyKeyPress.faceOffset(isPressed: false, depth: 2, reduceMotion: false) == 0)
        #expect(EddyKeyPress.faceOffset(isPressed: true, depth: 2, reduceMotion: false) == 2)
        #expect(EddyKeyPress.shadowOffset(isPressed: false, depth: 2, reduceMotion: false, isEnabled: true) == 2)
        #expect(EddyKeyPress.shadowOffset(isPressed: true, depth: 2, reduceMotion: false, isEnabled: true) == nil)
        #expect(!EddyKeyPress.darkensFace(isPressed: true, reduceMotion: false))
    }

    @Test func reduceMotionDarkensInsteadOfMoving() {
        #expect(EddyKeyPress.faceOffset(isPressed: true, depth: 2, reduceMotion: true) == 0)
        #expect(EddyKeyPress.shadowOffset(isPressed: true, depth: 2, reduceMotion: true, isEnabled: true) == 2)
        #expect(EddyKeyPress.darkensFace(isPressed: true, reduceMotion: true))
        #expect(!EddyKeyPress.darkensFace(isPressed: false, reduceMotion: true))
    }

    @Test func disabledKeysAreFlat() {
        #expect(EddyKeyPress.shadowOffset(isPressed: false, depth: 2, reduceMotion: false, isEnabled: false) == nil)
        #expect(EddyKeyPress.shadowOffset(isPressed: false, depth: 0, reduceMotion: false, isEnabled: true) == nil)
    }

    @Test func keyColoursFollowKindStateAndSurroundings() {
        let p = EddyPalette.book
        let primary = EddyKeyColors.resolve(.primary, palette: p, isEnabled: true, isPressed: false, reduceMotion: false,
                                            onInverse: false)
        #expect(primary.face == p.inverseBg && primary.foreground == p.inverseFg && primary.shadow == p.keyShadow)
        #expect(primary.border == nil)
        let secondary = EddyKeyColors.resolve(.secondary, palette: p, isEnabled: true, isPressed: false,
                                              reduceMotion: false, onInverse: false)
        #expect(secondary.face == p.cell && secondary.border == p.keyEdge && secondary.shadow == p.keyEdge)
        let disabled = EddyKeyColors.resolve(.primary, palette: p, isEnabled: false, isPressed: false,
                                             reduceMotion: false, onInverse: false)
        #expect(disabled.face == p.muted)
        let darkened = EddyKeyColors.resolve(.primary, palette: p, isEnabled: true, isPressed: true, reduceMotion: true,
                                             onInverse: false)
        #expect(darkened.face == p.ink2)
        // On the rest card: the primary key is the light sheet with ink text, the secondary a raised ink face.
        let skip = EddyKeyColors.resolve(.primary, palette: p, isEnabled: true, isPressed: false, reduceMotion: false,
                                         onInverse: true)
        #expect(skip.face == p.inverseFg && skip.foreground == p.ink)
        let adjust = EddyKeyColors.resolve(.secondary, palette: p, isEnabled: true, isPressed: false,
                                           reduceMotion: false, onInverse: true)
        #expect(adjust.face == p.inverseRaised && adjust.foreground == p.inverseFg)
    }

    @Test func checkboxIsATwentySixPointKey() {
        #expect(EddyCheckboxBox.side(.regular) == 26)
        #expect(EddyCheckboxBox.side(.large) == 44)
    }

    /// DONE is the green tag; SKIPPED is outlined; the rest are ink.
    @Test func planStatusTags() {
        #expect(StatusBadge.tone(.done) == .done)
        #expect(StatusBadge.tone(.skipped) == .outlined)
        #expect(StatusBadge.tone(.planned) == .ink)
        #expect(StatusBadge.tone(.started) == .ink)
    }
}

/// `RecoveryColor` keeps its OKLCH ramp; each theme supplies its own three stops (§8).
struct RecoveryRampThemeTests {
    @Test func defaultStopsAreLights() {
        #expect(RecoveryColor.defaultStops == EddyPalette.light.recovery)
        #expect(RecoveryColor.rgb(for: 40) == RecoveryColor.rgb(for: 40, stops: EddyPalette.light.recovery))
    }

    @Test func eachThemeHitsItsStops() {
        for palette in [EddyPalette.book, .light, .dark] {
            let stops = palette.recovery
            #expect(RecoveryColor.rgb(for: 0, stops: stops) == stops.low)
            #expect(RecoveryColor.rgb(for: 60, stops: stops) == stops.mid)
            #expect(RecoveryColor.rgb(for: 90, stops: stops) == stops.high)
            #expect(RecoveryColor.rgb(for: 100, stops: stops) == stops.high)
            #expect(RecoveryColor.rgb(for: -10, stops: stops) == stops.low)
            #expect(palette.recoveryRGB(for: 45) == RecoveryColor.rgb(for: 45, stops: stops))
        }
    }

    @Test func eachThemesRampIsContinuous() {
        for palette in [EddyPalette.book, .light, .dark] {
            var previous = RecoveryColor.rgb(for: 0, stops: palette.recovery)
            for pct in stride(from: 0.5, through: 100, by: 0.5) {
                let c = RecoveryColor.rgb(for: pct, stops: palette.recovery)
                let step: Double = abs(c.r - previous.r) + abs(c.g - previous.g) + abs(c.b - previous.b)
                #expect(step < 0.05)
                previous = c
            }
        }
    }

    @Test func themesDiffer() {
        #expect(RecoveryColor.rgb(for: 30, stops: EddyPalette.book.recovery)
            != RecoveryColor.rgb(for: 30, stops: EddyPalette.dark.recovery))
    }

    @Test func readyShortText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(RecoverySummary.readyShortText(nil, now: now) == "now")
        #expect(RecoverySummary.readyShortText(now.addingTimeInterval(-60), now: now) == "now")
        #expect(RecoverySummary.readyShortText(now.addingTimeInterval(33.2 * 3_600), now: now) == "+34h")
        #expect(RecoverySummary.readyShortText(now.addingTimeInterval(600), now: now) == "+1h")
        #expect(RecoverySummary.readyShortText(now.addingTimeInterval(80 * 3_600), now: now) == "+4d")
    }
}

/// Fonts, the type scale and small formatting helpers of the components.
@MainActor
struct DesignComponentTests {
    /// UIAppFonts registers the six JetBrains Mono faces in the app (and the widget extension).
    @Test func jetBrainsMonoIsRegistered() {
        for weight in EddyWeight.allCases {
            #expect(UIFont(name: weight.postScriptName, size: 12) != nil, "\(weight.postScriptName) is not registered")
        }
    }

    @Test func typeScaleMatchesTheSpec() {
        #expect(EddyTextStyle.display.size == 34 && EddyTextStyle.display.weight == .light)
        #expect(EddyTextStyle.timer.size == 46 && EddyTextStyle.timer.weight == .light)
        #expect(EddyTextStyle.button.weight == .extraBold && EddyTextStyle.button.isUppercase)
        #expect(EddyTextStyle.label.isUppercase && EddyTextStyle.micro.isUppercase && !EddyTextStyle.body.isUppercase)
        // No Light weight below 20 pt.
        for style in EddyTextStyle.allCases where style.weight == .light {
            #expect(style.size >= 20)
        }
    }

    @Test func gaugeFillsRoundToFivePercentCells() {
        #expect(EddyGauge.filledCells(0) == 0)
        #expect(EddyGauge.filledCells(52) == 10)
        #expect(EddyGauge.filledCells(100) == 20)
        #expect(EddyGauge.filledCells(140) == 20)
        #expect(EddyGauge.filledCells(-3) == 0)
        #expect(EddyGauge.filledCells(.nan) == 0)
    }

    @Test func buttonsAreBracketed() {
        #expect(EddyButton.bracketed("Start") == "[ Start ]")
        #expect(EddyButton.bracketed("Skip", size: .small) == "[Skip]")
    }

    /// The rest card names the next set briefly; the long line stays in the rest-over alert.
    @Test func restCardShortensTheNextSet() {
        #expect(RestTimerBar.shortDetail("Next: Bench Press · set 2/3 · 62.5 kg × 8") == "next Bench Press · set 2/3")
        #expect(RestTimerBar.shortDetail("Next: Pushups") == "next Pushups")
        #expect(RestTimerBar.shortDetail("") == "")
        #expect(RestTimerBar.progress(remaining: 30, total: 120) == 0.75)
        #expect(RestTimerBar.progress(remaining: 200, total: 120) == 0)
        #expect(RestTimerBar.progress(remaining: 10, total: 0) == 0)
    }

    /// Perf: the rest card draws a fixed countdown range that the system counts down, so its body runs only when the
    /// rest changes. Read a second apart, a running rest gives the same end and the same bar; a paused one is frozen.
    @Test func restCardClockIsFixedUntilTheRestChanges() throws {
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        var state = RestTimerState()
        #expect(RestTimerBar.Clock(state, now: t0) == nil)
        state.start(seconds: 90, now: t0)
        let a = try #require(RestTimerBar.Clock(state, now: t0.addingTimeInterval(6)))
        let b = try #require(RestTimerBar.Clock(state, now: t0.addingTimeInterval(7)))
        #expect(a.range.upperBound == t0.addingTimeInterval(90))
        #expect(b.range.upperBound == a.range.upperBound)
        #expect(a.fullRange == t0...t0.addingTimeInterval(90))
        #expect(b.fullRange == a.fullRange)
        #expect(!a.paused && a.total == 90)

        state.adjust(by: 15, now: t0.addingTimeInterval(7))   // +15: the bar's start stays where the rest began
        let adjusted = try #require(RestTimerBar.Clock(state, now: t0.addingTimeInterval(8)))
        #expect(adjusted.fullRange == t0...t0.addingTimeInterval(105))

        state.pause(now: t0.addingTimeInterval(10))
        let paused = try #require(RestTimerBar.Clock(state, now: t0.addingTimeInterval(30)))
        #expect(paused.paused)
        #expect(paused.remaining == 95)
        #expect(RestTimerBar.Clock(state, now: t0.addingTimeInterval(500))?.remaining == 95)
        #expect(RestTimerBar.Clock(RestTimerState.idle, now: t0) == nil)
    }

    @Test func clocksAreZeroPadded() {
        // The rest card's total, beside its padded countdown (`RestTimerBar.Clock.countdown`).
        #expect(TimeText.paddedClock(84, rounding: .up) == "01:24")
        #expect(TimeText.paddedClock(0, rounding: .up) == "00:00")
        #expect(TimeText.paddedClock(119.2, rounding: .up) == "02:00")
        #expect(TodaySummaryGrid.ratio(8, 22) == "08/22")
    }

    @Test func workoutsThisWeekStartOnMonday() throws {
        let tz = try #require(TimeZone(identifier: "Australia/Sydney"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        // Wednesday 7 October 2026, noon in Sydney.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 7, hour: 12)))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 7)))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 4, hour: 18)))
        #expect(TodaySummaryGrid.workoutsThisWeek([monday, sunday, now], now: now, timeZone: tz) == 2)
    }
}
