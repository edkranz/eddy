import Foundation

/// A planned workout's local start (`planned_workouts.date` + `start_time`, notifications spec §6.1) as an instant.
/// Same rule as the server's `planStartEpoch` (backend/src/lib/zoned.ts): a time inside a DST gap moves later by the
/// gap, a repeated time takes its first occurrence. `PlanTimeTests` checks both against shared fixtures.
enum PlanTime {
    /// `remind_before_min` bounds (server §6.3): 0 = at the start, 1440 = 24 hours before the start.
    static let remindBeforeRange = 0...1440

    static func instant(date: String, startTime: String, timeZone: TimeZone) -> Date? {
        guard let minutes = NotificationScheduler.minutes(fromHHMM: startTime), let day = localDay(date, timeZone: timeZone)
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // `after:` is exclusive, so start one second before the local midnight.
        return calendar.nextDate(after: day.addingTimeInterval(-1),
                                 matching: DateComponents(hour: minutes / 60, minute: minutes % 60, second: 0),
                                 matchingPolicy: .nextTimePreservingSmallerComponents,
                                 repeatedTimePolicy: .first, direction: .forward)
    }

    /// The start of local `date` ("YYYY-MM-DD") in `timeZone`.
    static func localDay(_ date: String, timeZone: TimeZone) -> Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let noon = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
        else { return nil }
        return calendar.startOfDay(for: noon)
    }

    /// "17:30" in the user's 12/24-hour style, for notification copy.
    static func display(_ startTime: String) -> String {
        guard let minutes = NotificationScheduler.minutes(fromHHMM: startTime) else { return startTime }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: minutes / 60, minute: minutes % 60))
        guard let date else { return startTime }
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone))
    }

    /// "30 min before", "1 h before", "At start", "24 h before". 1440 is 24 hours before the start, not "the day
    /// before at the same time": across a DST change the wall time differs by an hour (server `remind_at` agrees).
    static func reminderLabel(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "At start"
        case let m where m % 60 == 0: return "\(m / 60) h before"
        default: return "\(minutes) min before"
        }
    }
}
