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
}
