import Foundation
import Testing
@testable import Eddy

/// The server's `planStartEpoch` reads the same fixture file (backend/test/plan-start-time.test.ts), so the device and
/// the server place a plan at the same instant, including DST gaps (one hour later) and repeats (first occurrence).
@Suite struct PlanTimeTests {
    struct Case: Decodable {
        let date: String
        let start_time: String
        let timezone: String
        let starts_at: String
        let note: String
    }

    static func cases() throws -> [Case] {
        let url = try #require(Bundle(for: PlanTimeBundleToken.self).url(forResource: "plan-time-cases", withExtension: "json"))
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    @Test func matchesTheServerFixtures() throws {
        let cases = try Self.cases()
        #expect(cases.count >= 8)
        for c in cases {
            let tz = try #require(TimeZone(identifier: c.timezone))
            let instant = PlanTime.instant(date: c.date, startTime: c.start_time, timeZone: tz)
            #expect(instant.map(ISO8601.string(from:)) == c.starts_at, "\(c.date) \(c.start_time) \(c.timezone): \(c.note)")
        }
    }

    @Test func rejectsMalformedInput() {
        let tz = TimeZone(identifier: "UTC")!
        #expect(PlanTime.instant(date: "2026-10-06", startTime: "5pm", timeZone: tz) == nil)
        #expect(PlanTime.instant(date: "tomorrow", startTime: "17:00", timeZone: tz) == nil)
    }

    @Test func reminderLabels() {
        #expect(PlanTime.reminderLabel(0) == "At start")
        #expect(PlanTime.reminderLabel(30) == "30 min before")
        #expect(PlanTime.reminderLabel(120) == "2 h before")
        #expect(PlanTime.reminderLabel(1440) == "The day before")
    }
}

private final class PlanTimeBundleToken {}
