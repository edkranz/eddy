import Foundation

enum MonthGrid {
    static let rows = 6
    /// Six full weeks: enough for any month, and the same for every month so the calendar's height never changes.
    static let cellCount = rows * 7

    /// Cells for the month containing `month`, starting on the calendar's first weekday. `nil` = padding.
    /// Always `cellCount` long.
    static func cells(for month: Date, calendar: Calendar) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let dayCount = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let first = interval.start
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for offset in 0..<dayCount {
            cells.append(calendar.date(byAdding: .day, value: offset, to: first))
        }
        while cells.count < cellCount { cells.append(nil) }
        return cells
    }

    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }
}

enum HistoryIndex {
    static func dayKeys(_ starts: [Date], calendar: Calendar) -> Set<String> {
        Set(starts.map { EddyCalendar.dayKey($0, calendar: calendar) })
    }

    /// The instants of `month`'s calendar month: the calendar only marks (and the list only shows) those days, so the
    /// day keys are built for that month's workouts, not every workout ever, on each History redraw.
    static func monthRange(_ month: Date, calendar: Calendar) -> Range<Date> {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return month..<month }
        return interval.start..<interval.end
    }
}
