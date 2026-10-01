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
        #expect(cells.count == 35)
        #expect(cells[0] == nil)
        #expect(cells[1].map { calendar.component(.day, from: $0) } == 1)
        #expect(cells.compactMap { $0 }.count == 30)
        #expect(cells.count % 7 == 0)
    }

    @Test func february2026StartsOnSundayWithSixBlanks() {
        let cells = MonthGrid.cells(for: date(2026, 2, 10), calendar: calendar)
        #expect(cells.prefix(6).allSatisfy { $0 == nil })
        #expect(cells[6].map { calendar.component(.day, from: $0) } == 1)
        #expect(cells.compactMap { $0 }.count == 28)
    }

    @Test func weekdayHeadersStartOnMonday() {
        #expect(MonthGrid.weekdaySymbols(calendar: calendar) == ["M", "T", "W", "T", "F", "S", "S"])
    }

    @Test func dayKeysUseTheUserTimezone() throws {
        let lateUTC = try RepoFixtures.isoDate("2026-09-01T22:00:00.000Z") // 2 Sep in Sydney
        #expect(HistoryIndex.dayKeys([lateUTC], calendar: calendar) == ["2026-09-02"])
    }
}
