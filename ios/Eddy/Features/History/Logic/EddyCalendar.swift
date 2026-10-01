import Foundation

/// Monday-first calendar in the user's timezone (user_settings.timezone). Used for weeks, days and the month grid.
enum EddyCalendar {
    static let defaultTimeZoneId = "Australia/Sydney"

    static func calendar(timeZoneId: String) -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: timeZoneId) ?? TimeZone(identifier: defaultTimeZoneId) ?? .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    static func weekStart(of date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// `YYYY-MM-DD` in the calendar's timezone.
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
