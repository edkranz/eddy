import Foundation
import Testing
@testable import Eddy

struct ProteinMathTests {
    private let sydney = TimeZone(identifier: "Australia/Sydney")!
    private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func targetIsGPerKgTimesWeightOrNil() {
        #expect(ProteinMath.target(gPerKg: 1.6, bodyweightKg: 80) == 128)
        #expect(ProteinMath.target(gPerKg: 1.8, bodyweightKg: 81.3) == 146.3)
        #expect(ProteinMath.target(gPerKg: 1.6, bodyweightKg: nil) == nil)
        #expect(ProteinMath.target(gPerKg: 1.6, bodyweightKg: 0) == nil)
    }

    @Test func lateNightLogsCountTowardTheLocalDay() {
        let s = ProteinMath.summary(entries: [
            ProteinEntry(at: at("2026-09-30T13:30:00Z"), proteinG: 30),
            ProteinEntry(at: at("2026-09-29T14:30:00Z"), proteinG: 20),
            ProteinEntry(at: at("2026-09-29T13:30:00Z"), proteinG: 50),
        ], now: at("2026-09-30T13:45:00Z"), timeZone: sydney, gPerKg: 1.6, bodyweightKg: 80)
        #expect(s == ProteinSummaryValue(todayG: 50, targetG: 128, avg7dG: 50))
    }

    @Test func handlesTheDaylightSavingSwitch() {
        let s = ProteinMath.summary(entries: [ProteinEntry(at: at("2026-10-04T13:30:00Z"), proteinG: 25)],
                                    now: at("2026-10-05T01:00:00Z"), timeZone: sydney, gPerKg: 1.6, bodyweightKg: nil)
        #expect(s.todayG == 25)
        #expect(s.targetG == nil)
    }

    @Test func averagesOnlyLoggedDaysInTheSevenBeforeToday() {
        let s = ProteinMath.summary(entries: [
            ProteinEntry(at: at("2026-09-29T02:00:00Z"), proteinG: 30),
            ProteinEntry(at: at("2026-09-29T08:00:00Z"), proteinG: 10),
            ProteinEntry(at: at("2026-09-27T02:00:00Z"), proteinG: 60),
            ProteinEntry(at: at("2026-09-23T02:00:00Z"), proteinG: 20),
            ProteinEntry(at: at("2026-09-22T02:00:00Z"), proteinG: 999),
            ProteinEntry(at: at("2026-09-30T01:00:00Z"), proteinG: 33.33),
        ], now: at("2026-09-30T02:00:00Z"), timeZone: sydney, gPerKg: 1.6, bodyweightKg: 80)
        #expect(s == ProteinSummaryValue(todayG: 33.3, targetG: 128, avg7dG: 40))
    }

    @Test func lastDaysIsOldestFirstAndIncludesEmptyDays() {
        let days = ProteinMath.lastDays(3, entries: [ProteinEntry(at: at("2026-09-29T02:00:00Z"), proteinG: 40)],
                                        now: at("2026-09-30T02:00:00Z"), timeZone: sydney)
        #expect(days.map(\.day) == ["2026-09-28", "2026-09-29", "2026-09-30"])
        #expect(days.map(\.totalG) == [0, 40, 0])
    }

    @Test func proteinFromGramsAndClamp() {
        #expect(ProteinMath.protein(per100g: 22.5, grams: 150) == 33.8)
        #expect(ProteinMath.clampGPerKg(1.7000000000000002) == 1.7)
        #expect(ProteinMath.clampGPerKg(0.8) == 1.2)
        #expect(ProteinMath.clampGPerKg(3) == 2.2)
        #expect(ProteinMath.defaultGPerKg == 1.6)
    }

    /// Spec §7 G: a chart tap picks the day whose bar it lands on (bars bin by the device calendar, so the nearest
    /// day's midpoint, within 13 h).
    @Test func aChartTapPicksTheNearestDay() {
        let days = ProteinMath.lastDays(3, entries: [], now: at("2026-09-30T02:00:00Z"), timeZone: sydney)
        #expect(ProteinWeekChart.day(nearest: at("2026-09-28T20:00:00Z"), in: days)?.day == "2026-09-29")
        #expect(ProteinWeekChart.day(nearest: at("2026-09-27T15:00:00Z"), in: days)?.day == "2026-09-28")
        #expect(ProteinWeekChart.day(nearest: at("2026-10-05T00:00:00Z"), in: days) == nil)
    }
}
