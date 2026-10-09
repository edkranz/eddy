import Foundation

/// The date and time formats Eddy prints, always in the time zone the caller passes: the user's
/// (`user_settings.timezone`, `AppModel.timeZone`), never the device's. A workout started at 07:05 in Sydney then reads
/// 07:05 on the list, on its detail and in the widget, even while the phone is set to another zone. The words follow
/// the device's language and region (these are dates for reading, unlike `DayKey`); `locale` is for tests.
/// Compiled into the app and the widget extension.
extension Date {
    /// A moment in full: "9 Oct 2026 at 7:05 pm" (en_AU). Detail screens: a workout's start, a log, a key's last use.
    func eddyDateTime(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }

    /// The day only: "9 Oct 2026" (en_AU). Photos, measurements, records.
    func eddyDate(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone))
    }

    /// A day in words: "Friday, 9 October 2026" (en_AU). The selected day's title, a calendar cell's spoken label.
    func eddyFullDate(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: locale, timeZone: timeZone))
    }

    /// The time only: "7:05 pm" (en_AU). Prompts, holds, a food log within its day.
    func eddyTime(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
    }

    /// A time within the coming week: "Thu 2:50 am" (en_AU). When a muscle is ready, the next GTG prompt on another day.
    func eddyWeekdayTime(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated).hour().minute())
    }

    /// A list row's start: "Fri 9 Oct, 7:05 pm" (en_AU), the weekday first so a week of rows scans by day.
    func eddyWeekdayDateTime(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday().day().month().hour().minute())
    }
}
