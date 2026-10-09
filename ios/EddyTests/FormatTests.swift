import Foundation
import Testing
@testable import Eddy

/// The shared formatters (`TimeText`, `NumberText`, `UnitFormatter.distance`, `DayKey`, `Date.eddy…`): each figure
/// reads one way on every screen.
struct TimeTextTests {
    @Test func sessionDurationsReadInWords() {
        #expect(TimeText.duration(0) == "0 s")
        #expect(TimeText.duration(45) == "45 s")
        #expect(TimeText.duration(59) == "59 s")
        #expect(TimeText.duration(59.6) == "1 min")          // rounds to 60 s
        #expect(TimeText.duration(60) == "1 min")
        #expect(TimeText.duration(42 * 60 + 20) == "42 min")
        #expect(TimeText.duration(61 * 60) == "1 h 1 min")
        #expect(TimeText.duration(75 * 60 + 12) == "1 h 15 min")
        #expect(TimeText.duration(3_599) == "1 h")
        #expect(TimeText.duration(10 * 3600) == "10 h")
        #expect(TimeText.duration(-30) == "0 s")
        #expect(TimeText.duration(.infinity) == "0 s")
    }

    @Test func setTimesReadInSecondsThenAsAClock() {
        #expect(TimeText.short(0) == "0 s")
        #expect(TimeText.short(45) == "45 s")
        #expect(TimeText.short(12.5) == "12.5 s")
        #expect(TimeText.short(12.46) == "12.5 s")
        #expect(TimeText.short(59) == "59 s")
        #expect(TimeText.short(59.96) == "1:00")
        #expect(TimeText.short(60) == "1:00")
        #expect(TimeText.short(90) == "1:30")
        #expect(TimeText.short(3_725) == "62:05")
    }

    @Test func clocksAreMinutesAndPaddedSeconds() {
        #expect(TimeText.clock(0) == "0:00")
        #expect(TimeText.clock(45) == "0:45")
        #expect(TimeText.clock(59) == "0:59")
        #expect(TimeText.clock(60) == "1:00")
        #expect(TimeText.clock(102) == "1:42")
        #expect(TimeText.clock(61 * 60) == "61:00")
        #expect(TimeText.clock(-5) == "0:00")
        // A countdown's total rounds up like the countdown; a pace rounds down; anything else to the nearest.
        #expect(TimeText.clock(119.2, rounding: .up) == "2:00")
        #expect(TimeText.clock(308.9, rounding: .down) == "5:08")
        #expect(TimeText.clock(84.5) == "1:25")
        #expect(TimeText.clock(Double.nan) == "0:00")
    }

    @Test func paddedClocksMatchTheInAppTimer() {
        #expect(TimeText.paddedClock(45) == "00:45")
        #expect(TimeText.paddedClock(84) == "01:24")
        #expect(TimeText.paddedClock(754) == "12:34")
        #expect(TimeText.paddedClock(-3) == "00:00")
    }

    @Test func longClocksRollIntoHours() {
        #expect(TimeText.longClock(0) == "0:00")
        #expect(TimeText.longClock(2_530) == "42:10")
        #expect(TimeText.longClock(3_599) == "59:59")
        #expect(TimeText.longClock(3_600) == "1:00:00")
        #expect(TimeText.longClock(3_730) == "1:02:10")
        #expect(TimeText.longClock(10 * 3600 + 5) == "10:00:05")
        #expect(TimeText.longClock(-1.0) == "0:00")
    }
}

struct NumberTextTests {
    @Test func decimalsArePOSIXTrimmedAndRoundedHalfAway() {
        #expect(NumberText.short(3) == "3")
        #expect(NumberText.short(1.5) == "1.5")
        #expect(NumberText.short(0.25) == "0.25")
        #expect(NumberText.short(102.50) == "102.5")
        #expect(NumberText.short(0.25, maxFractionDigits: 1) == "0.3")
        #expect(NumberText.short(12.26, maxFractionDigits: 1) == "12.3")
        #expect(NumberText.short(12_345.6, maxFractionDigits: 1) == "12345.6")   // no grouping
        #expect(NumberText.short(6420.5, maxFractionDigits: 0) == "6421")
        #expect(NumberText.short(-0.04, maxFractionDigits: 1) == "0")
        #expect(NumberText.short(-2.25, maxFractionDigits: 1) == "-2.3")
        #expect(NumberText.short(.infinity) == "0")
        #expect(NumberText.short(1e20) == "100000000000000000000")
    }

    /// A food's protein, a skill's criterion and a measurement all print through `NumberText.short` at one decimal.
    @Test func everyDisplayDecimalSharesTheRule() {
        #expect(NumberText.short(12.5, maxFractionDigits: 1) == "12.5")
        #expect(NumberText.short(12.25, maxFractionDigits: 1) == "12.3")
        #expect(SkillCriterion.format(12.25, unit: "s") == "12.3 s")
        #expect(MeasureUnits.format(12.25, .percent, imperial: false) == "12.3%")
        #expect(FoodItem.sample("afcd-egg", "Egg", protein: 12.6).proteinLabel == "12.6 g protein / 100 g")
    }

    @Test func inputStillAcceptsACommaOrAPoint() {
        #expect(DecimalInput.parse("12,5") == 12.5)
        #expect(DecimalInput.parse("12.5") == 12.5)
        #expect(MeasureUnits.parse("82,5") == 82.5)
    }
}

struct SetTextTests {
    @Test func historyLinesUseTheSharedTimesAndTheUsersDistanceUnit() {
        #expect(SetFormatter.describe(SetSummary(type: "normal", holdS: 90), trackingType: "hold", imperial: false) == "1:30")
        #expect(SetFormatter.describe(SetSummary(type: "normal", holdS: 12.5), trackingType: "hold", imperial: false) == "12.5 s")
        #expect(SetFormatter.describe(SetSummary(type: "normal", durationS: 45), trackingType: "duration", imperial: false) == "45 s")
        #expect(SetFormatter.describe(SetSummary(type: "normal", durationS: 1500, distanceM: 5000), trackingType: "distance_duration",
                                      imperial: false) == "5 km in 25:00")
        #expect(SetFormatter.describe(SetSummary(type: "normal", durationS: 1500, distanceM: 5000), trackingType: "distance_duration",
                                      imperial: true) == "3.11 mi in 25:00")
    }
}

struct DayKeyTests {
    let sydney = TimeZone(identifier: "Australia/Sydney")!

    @Test func theDayIsTheUsersNotUTCs() {
        let d = ISO8601.date(from: "2026-09-30T20:00:00.000Z")!
        #expect(DayKey.string(d, timeZone: sydney) == "2026-10-01")
        #expect(DayKey.string(d, timeZone: .gmt) == "2026-09-30")
    }

    @Test func midnightAcrossDaylightSavingChanges() {
        // Sydney springs forward at 02:00 on Sunday 4 October 2026 (+10 → +11) and falls back on 5 April 2026.
        #expect(DayKey.string(ISO8601.date(from: "2026-10-03T14:30:00.000Z")!, timeZone: sydney) == "2026-10-04")   // 00:30 +10
        #expect(DayKey.string(ISO8601.date(from: "2026-10-04T13:30:00.000Z")!, timeZone: sydney) == "2026-10-05")   // 00:30 +11
        #expect(DayKey.string(ISO8601.date(from: "2026-10-04T12:30:00.000Z")!, timeZone: sydney) == "2026-10-04")   // 23:30 +11
        #expect(DayKey.string(ISO8601.date(from: "2026-04-04T13:30:00.000Z")!, timeZone: sydney) == "2026-04-05")   // 00:30 +11
        #expect(DayKey.string(ISO8601.date(from: "2026-04-05T13:30:00.000Z")!, timeZone: sydney) == "2026-04-05")   // 23:30 +10
    }

    @Test func aDeviceCalendarNeverChangesTheKey() {
        let d = ISO8601.date(from: "2026-09-30T20:00:00.000Z")!
        for id in [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura, .iso8601, .gregorian] {
            var calendar = Calendar(identifier: id)
            calendar.timeZone = sydney
            #expect(DayKey.string(d, calendar: calendar) == "2026-10-01", "\(id)")
        }
    }

    @Test func digitsAreASCII() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ar_EG")
        calendar.timeZone = .gmt
        #expect(DayKey.string(Date(timeIntervalSince1970: 0), calendar: calendar) == "1970-01-01")
    }
}

struct DateTextTests {
    /// 2026-10-09 09:05 UTC: 14:35 in Kolkata (+5:30), 20:05 in Sydney (+11), so neither is the device's zone in CI.
    let instant = Date(timeIntervalSince1970: 1_791_536_700)
    let kolkata = TimeZone(identifier: "Asia/Kolkata")!
    let sydney = TimeZone(identifier: "Australia/Sydney")!
    let gb = Locale(identifier: "en_GB")

    @Test func everyFormatUsesTheZoneItIsGiven() {
        #expect(instant.eddyTime(in: kolkata, locale: gb) == "14:35")
        #expect(instant.eddyTime(in: sydney, locale: gb) == "20:05")
        #expect(instant.eddyDateTime(in: kolkata, locale: gb).hasSuffix("14:35"))
        #expect(instant.eddyDateTime(in: kolkata, locale: gb).hasPrefix("9 Oct 2026"))
        #expect(instant.eddyWeekdayDateTime(in: sydney, locale: gb).hasPrefix("Fri 9 Oct"))
        #expect(instant.eddyWeekdayDateTime(in: sydney, locale: gb).hasSuffix("20:05"))
        #expect(instant.eddyDate(in: kolkata, locale: gb) == "9 Oct 2026")
        #expect(instant.eddyFullDate(in: kolkata, locale: gb) == "Friday, 9 October 2026")
        #expect(instant.eddyWeekdayDate(in: sydney, locale: gb) == "Fri 9 Oct")
        #expect(instant.eddyLongWeekdayDate(in: sydney, locale: gb) == "Friday 9 October")
        #expect(instant.eddyDayMonth(in: sydney, locale: gb) == "9 Oct")
        #expect(instant.eddyDayMonthRange(to: instant.addingTimeInterval(6 * 86_400), in: sydney, locale: gb)
                == "9 Oct – 15 Oct")
        #expect(instant.eddyMonthYear(in: sydney, locale: gb) == "October 2026")
        #expect(instant.eddyMonth(in: sydney, locale: gb) == "October")
    }

    /// The month too: 23:30 UTC on 31 October is already November in Sydney.
    @Test func theMonthFollowsTheZone() {
        let halloween = Date(timeIntervalSince1970: 1_793_489_400)   // 2026-10-31 23:30 UTC
        #expect(halloween.eddyMonth(in: .gmt, locale: gb) == "October")
        #expect(halloween.eddyMonth(in: sydney, locale: gb) == "November")
    }

    @Test func theDayFollowsTheZoneToo() {
        // 23:30 UTC on the 9th is already the 10th in Sydney.
        let late = Date(timeIntervalSince1970: 1_791_536_700 + 14 * 3600 + 25 * 60)
        #expect(late.eddyDate(in: sydney, locale: gb) == "10 Oct 2026")
        #expect(late.eddyDate(in: .gmt, locale: gb) == "9 Oct 2026")
    }
}
