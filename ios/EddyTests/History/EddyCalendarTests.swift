import Foundation
import Testing
@testable import Eddy

struct EddyCalendarTests {
    let sydney = EddyCalendar.calendar(timeZoneId: "Australia/Sydney")

    @Test func weeksStartOnMondayInTheUserTimezone() throws {
        let wednesday = try RepoFixtures.isoDate("2026-09-01T22:00:00.000Z") // Wed 08:00 AEST
        #expect(EddyCalendar.dayKey(EddyCalendar.weekStart(of: wednesday, calendar: sydney), calendar: sydney) == "2026-08-31")
        let mondayEarly = try RepoFixtures.isoDate("2026-09-06T15:00:00.000Z") // Mon 01:00 AEST, still Sunday in UTC
        #expect(EddyCalendar.dayKey(EddyCalendar.weekStart(of: mondayEarly, calendar: sydney), calendar: sydney) == "2026-09-07")
    }

    @Test func handlesTheDaylightSavingWeekend() throws {
        let sundayLate = try RepoFixtures.isoDate("2026-10-04T12:30:00.000Z") // Sun 23:30 AEDT
        let mondayEarly = try RepoFixtures.isoDate("2026-10-04T13:30:00.000Z") // Mon 00:30 AEDT
        #expect(EddyCalendar.dayKey(EddyCalendar.weekStart(of: sundayLate, calendar: sydney), calendar: sydney) == "2026-09-28")
        #expect(EddyCalendar.dayKey(EddyCalendar.weekStart(of: mondayEarly, calendar: sydney), calendar: sydney) == "2026-10-05")
    }

    @Test func unknownTimezoneFallsBackToSydney() {
        #expect(EddyCalendar.calendar(timeZoneId: "Not/AZone").timeZone.identifier == "Australia/Sydney")
        #expect(EddyCalendar.calendar(timeZoneId: "UTC").firstWeekday == 2)
    }
}
