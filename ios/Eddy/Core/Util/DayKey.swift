import Foundation

/// A calendar day as Eddy keys it: "2026-10-09" (`planned_workouts.date`, protein days, GTG days, the month grid).
/// One implementation, so every screen buckets an instant into the same day. Always the Gregorian date in the time zone
/// the caller names (the user's, `user_settings.timezone`): never the device's zone, and never the device's calendar,
/// whose year would be 2569 under the Buddhist calendar. Digits are ASCII whatever the locale.
enum DayKey {
    /// "2026-10-09" for `date` in `timeZone`.
    static func string(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return format(calendar.dateComponents([.year, .month, .day], from: date))
    }

    /// With a calendar built once for a whole list (a `Calendar` per entry was most of a Today redraw's protein cost).
    /// Only its time zone counts: a non-Gregorian calendar is swapped for a Gregorian one in the same zone. (ISO 8601's
    /// calendar, which `EddyCalendar` uses for Monday weeks, has the Gregorian year, month and day.)
    static func string(_ date: Date, calendar: Calendar) -> String {
        switch calendar.identifier {
        case .gregorian, .iso8601: format(calendar.dateComponents([.year, .month, .day], from: date))
        default: string(date, timeZone: calendar.timeZone)
        }
    }

    private static func format(_ c: DateComponents) -> String {
        String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
