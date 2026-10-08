import Foundation
import Testing
@testable import Eddy

struct MonthGridTests {
    var calendar: Calendar {
        var c = EddyCalendar.calendar(timeZoneId: "Australia/Sydney")
        c.locale = Locale(identifier: "en_US_POSIX")
        c.firstWeekday = 2
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    @Test func september2026StartsOnTuesdayWithOneBlank() {
        let cells = MonthGrid.cells(for: date(2026, 9, 17), calendar: calendar)
        #expect(cells[0] == nil)
        #expect(cells[1].map { calendar.component(.day, from: $0) } == 1)
        #expect(cells.compactMap { $0 }.count == 30)
    }

    /// Every month fills the same six-row grid, so the calendar never changes height when paging
    /// (a changing height inside the History list sent its collection view into a layout loop).
    @Test func everyMonthHasSixFullRows() {
        for offset in 0..<24 {
            let month = calendar.date(byAdding: .month, value: offset, to: date(2026, 1, 15))!
            #expect(MonthGrid.cells(for: month, calendar: calendar).count == MonthGrid.cellCount)
        }
        #expect(MonthGrid.cellCount == 42)
    }

    @Test func february2026StartsOnSundayWithSixBlanks() {
        let cells = MonthGrid.cells(for: date(2026, 2, 10), calendar: calendar)
        #expect(cells.prefix(6).allSatisfy { $0 == nil })
        #expect(cells[6].map { calendar.component(.day, from: $0) } == 1)
        #expect(cells.compactMap { $0 }.count == 28)
    }

    /// The calendar's grid lines stop under the month's last week: 4 to 6 of the six rows.
    @Test func weeksCountsTheRowsThatHoldADay() {
        #expect(MonthGrid.weeks(in: MonthGrid.cells(for: date(2021, 2, 10), calendar: calendar)) == 4)
        #expect(MonthGrid.weeks(in: MonthGrid.cells(for: date(2026, 10, 8), calendar: calendar)) == 5)
        #expect(MonthGrid.weeks(in: MonthGrid.cells(for: date(2026, 8, 8), calendar: calendar)) == 6)
        #expect(MonthGrid.weeks(in: Array(repeating: nil, count: MonthGrid.cellCount)) == 0)
    }

    @Test func weekdayHeadersStartOnMonday() {
        #expect(MonthGrid.weekdaySymbols(calendar: calendar) == ["M", "T", "W", "T", "F", "S", "S"])
    }

    @Test func dayKeysUseTheUserTimezone() throws {
        let lateUTC = try RepoFixtures.isoDate("2026-09-01T22:00:00.000Z") // 2 Sep in Sydney
        #expect(HistoryIndex.dayKeys([lateUTC], calendar: calendar) == ["2026-09-02"])
    }

    /// Perf: History keys only the shown month's workouts; the month is the user's local month.
    @Test func theMonthRangeIsTheLocalMonth() throws {
        let range = HistoryIndex.monthRange(date(2026, 9, 15), calendar: calendar)
        #expect(range.contains(try RepoFixtures.isoDate("2026-08-31T14:00:00.000Z")))    // 1 Sep 00:00 Sydney
        #expect(!range.contains(try RepoFixtures.isoDate("2026-08-31T13:59:00.000Z")))   // 31 Aug 23:59 Sydney
        #expect(range.contains(try RepoFixtures.isoDate("2026-09-30T13:59:00.000Z")))    // 30 Sep 23:59 Sydney
        #expect(!range.contains(try RepoFixtures.isoDate("2026-09-30T14:00:00.000Z")))   // 1 Oct 00:00 Sydney
    }
}
