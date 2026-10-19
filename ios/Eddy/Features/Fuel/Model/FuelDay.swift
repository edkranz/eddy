import Foundation

/// Fuel's selected day (spec §7 G): a "YYYY-MM-DD" key in the settings time zone, so a time-zone change re-derives its
/// interval rather than shifting the day.
enum FuelDay {
    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Local midnight to the next local midnight (23 or 25 hours across DST), or nil for a key that is not a real day.
    static func interval(of day: String, timeZone: TimeZone) -> DateInterval? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let calendar = calendar(timeZone)
        guard let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              DayKey.string(start, calendar: calendar) == day,
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// The key `days` days later (earlier when negative).
    static func shift(_ day: String, by days: Int) -> String? {
        let utc = TimeZone(identifier: "UTC")!
        guard let start = interval(of: day, timeZone: utc)?.start,
              let shifted = calendar(utc).date(byAdding: .day, value: days, to: start) else { return nil }
        return DayKey.string(shifted, timeZone: utc)
    }

    /// When an entry added while viewing `day` is stamped: now on today, 12:00 local on a past day.
    static func entryTime(on day: String, now: Date, timeZone: TimeZone) -> Date {
        guard day != DayKey.string(now, timeZone: timeZone), let start = interval(of: day, timeZone: timeZone)?.start,
              let noon = calendar(timeZone).date(bySettingHour: 12, minute: 0, second: 0, of: start) else { return now }
        return noon
    }

    /// "Today", or the day's weekday and date.
    static func title(_ day: String, today: String, timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        guard day != today, let start = interval(of: day, timeZone: timeZone)?.start else { return "Today" }
        return start.addingTimeInterval(43_200).eddyWeekdayDate(in: timeZone, locale: locale)
    }
}
