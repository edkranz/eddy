import Foundation
import Testing
@testable import Eddy

struct RecoverySummaryTests {
    private func m(_ id: String, _ pct: Double, weekly: Double = 0) -> TrainingState.MuscleState {
        .init(id: id, recoveryPct: pct, readyAt: nil, weeklyHardSets: weekly, targetMin: 10, targetMax: 20, stretchMin7d: nil)
    }

    @Test func headline() {
        #expect(RecoverySummary.headline([]) == "No recovery data yet")
        #expect(RecoverySummary.headline([m("chest", 95), m("quads", 50), m("lats", 90)]) == "2 of 3 muscles ready")
    }
    @Test func mostFatigued() {
        let names = ["quads": "Quads", "chest": "Chest"]
        #expect(RecoverySummary.mostFatigued([m("chest", 80), m("quads", 50), m("lats", 95)], names: names) == ["Quads", "Chest"])
    }
    @Test func weeklyAndReady() {
        #expect(RecoverySummary.weeklyText(m("triceps", 90, weekly: 1.5)) == "1.5 of 10–20 hard sets")
        #expect(RecoverySummary.readyText(nil, timeZone: sydney) == "Ready now")
    }

    private let sydney = TimeZone(identifier: "Australia/Sydney")!
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let enUS = Locale(identifier: "en_US_POSIX")
    /// Strips the narrow no-break space some locales put before AM/PM.
    private func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }

    /// Ready-at is shown in the timezone from Settings, not the device's.
    @Test func readyTextUsesTheSettingsTimeZone() {
        let readyAt = ISO8601.date(from: "2026-10-01T02:50:03.732Z")!   // Thu 12:50 PM AEST = Wed 10:50 PM EDT
        #expect(plain(RecoverySummary.readyText(readyAt, timeZone: sydney, locale: enUS)) == "Ready Thu 12:50 PM")
        #expect(plain(RecoverySummary.readyText(readyAt, timeZone: newYork, locale: enUS)) == "Ready Wed 10:50 PM")
    }

    /// "As of" shows only the time when it is today in the settings timezone, and the date otherwise.
    @Test func asOfTextAddsTheDateWhenNotToday() {
        let asOf = ISO8601.date(from: "2026-09-30T21:02:00.000Z")!      // Thu 1 Oct 7:02 AM in Sydney
        let sameDay = ISO8601.date(from: "2026-10-01T05:00:00.000Z")!   // Thu 3 PM in Sydney
        let nextDay = ISO8601.date(from: "2026-10-01T15:00:00.000Z")!   // Fri 1 AM in Sydney
        let today = plain(RecoverySummary.asOfText(asOf, failed: false, timeZone: sydney, now: sameDay, locale: enUS))
        #expect(today == "As of 7:02 AM")
        let yesterday = plain(RecoverySummary.asOfText(asOf, failed: true, timeZone: sydney, now: nextDay, locale: enUS))
        #expect(yesterday.hasPrefix("As of Thu"))
        #expect(yesterday.contains("Oct") && yesterday.contains(" 1") && yesterday.hasSuffix("7:02 AM · offline"))
        // Same instant in New York is Wed 30 Sep 5:02 PM, a day before "now" there.
        let ny = plain(RecoverySummary.asOfText(asOf, failed: false, timeZone: newYork, now: nextDay, locale: enUS))
        #expect(ny.hasPrefix("As of Wed") && ny.contains("Sep") && ny.contains("30") && ny.hasSuffix("5:02 PM"))
        #expect(RecoverySummary.asOfText(nil, failed: false, timeZone: sydney) == "Loading…")
    }
    @Test func numberText() {
        #expect(NumberText.short(3) == "3")
        #expect(NumberText.short(0.25) == "0.25")
        #expect(NumberText.short(102.5) == "102.5")
    }
}
