import Foundation

/// Lower bounds for views' `@Query` date windows. A view re-initialised on every parent redraw (Today's cards, a tab's
/// list) builds its query in `init`: bounded by `Date.now - n`, the predicate changes every second and the query is
/// rebuilt and run again on each redraw. Bounded by the start of a local day, it is the same all day.
enum QueryWindow {
    /// The start of the local day `days` days before today (so at least `days` × 24 h ago).
    static func since(daysBefore days: Int, now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -days, to: today) ?? today.addingTimeInterval(-Double(days) * 86_400)
    }
}
