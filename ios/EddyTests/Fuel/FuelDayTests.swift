import Foundation
import Testing
@testable import Eddy

/// Spec §7 G: Fuel's selected day as a "YYYY-MM-DD" key in the settings time zone.
struct FuelDayTests {
    private let sydney = TimeZone(identifier: "Australia/Sydney")!
    private let london = TimeZone(identifier: "Europe/London")!
    private let gb = Locale(identifier: "en_GB")
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func intervalIsTheLocalDay() {
        #expect(FuelDay.interval(of: "2026-10-18", timeZone: sydney) == DateInterval(start: at("2026-10-17T13:00:00Z"), end: at("2026-10-18T13:00:00Z")))
        let dst = FuelDay.interval(of: "2026-10-04", timeZone: sydney)
        #expect(dst?.start == at("2026-10-03T14:00:00Z"))
        #expect(dst?.duration == 82_800)   // 23 h: clocks go forward
        #expect(FuelDay.interval(of: "2026-13-01", timeZone: sydney) == nil)
        #expect(FuelDay.interval(of: "nope", timeZone: sydney) == nil)
    }

    @Test func shiftCrossesMonthsAndYears() {
        #expect(FuelDay.shift("2026-10-01", by: -1) == "2026-09-30")
        #expect(FuelDay.shift("2026-01-01", by: -1) == "2025-12-31")
        #expect(FuelDay.shift("2026-10-18", by: 1) == "2026-10-19")
    }

    @Test func pastDayEntriesAreNoonLocalAcrossDSTAndAZoneChange() {
        let now = at("2026-10-19T03:15:00Z")   // 14:15 Mon 19 Oct in Sydney
        #expect(FuelDay.entryTime(on: "2026-10-19", now: now, timeZone: sydney) == now)
        let past = FuelDay.entryTime(on: "2026-10-10", now: now, timeZone: sydney)
        #expect(past == at("2026-10-10T01:00:00Z"))
        #expect(FuelDay.entryTime(on: "2026-10-04", now: now, timeZone: sydney) == at("2026-10-04T01:00:00Z"))
        #expect(DayKey.string(past, timeZone: london) == "2026-10-10")
    }

    @Test func titleIsTodayOrTheDate() {
        #expect(FuelDay.title("2026-10-19", today: "2026-10-19", timeZone: sydney, locale: gb) == "Today")
        #expect(FuelDay.title("2026-10-18", today: "2026-10-19", timeZone: sydney, locale: gb)
                == FuelDay.interval(of: "2026-10-18", timeZone: sydney)!.start.addingTimeInterval(43_200).eddyWeekdayDate(in: sydney, locale: gb))
    }
}
