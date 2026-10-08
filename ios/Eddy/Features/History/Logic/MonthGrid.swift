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

    /// How many of the grid's rows hold a day of the month (4…6): the calendar's grid lines stop under the last one.
    static func weeks(in cells: [Date?]) -> Int {
        guard let last = cells.lastIndex(where: { $0 != nil }) else { return 0 }
        return last / 7 + 1
    }

    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }
}

/// A planned run or rest day on the History calendar (rest-and-run spec §5): ● a run (filled once done or matched,
/// outlined while planned), – a rest day.
struct PlanDayMarker: Equatable, Sendable {
    enum Run: Equatable, Sendable { case planned, done }
    var run: Run?
    var rest = false

    /// VoiceOver's reading of the day's markers.
    var spoken: [String] {
        var out: [String] = []
        switch run {
        case .done: out.append("Run done")
        case .planned: out.append("Run planned")
        case nil: break
        }
        if rest { out.append("Rest day") }
        return out
    }
}

enum HistoryIndex {
    /// The run and rest markers of `month`'s days, by day key. Skipped plans and strength sessions mark nothing (a
    /// strength session shows as a logged workout); a day with a done run among several shows it done.
    static func planMarkers(_ plans: [(date: String, kind: PlanKind?, status: PlannedWorkoutStatus)], month: Date,
                            calendar: Calendar) -> [String: PlanDayMarker] {
        let prefix = String(EddyCalendar.dayKey(month, calendar: calendar).prefix(8))   // "2026-10-"
        var out: [String: PlanDayMarker] = [:]
        for plan in plans where plan.status != .skipped && plan.date.hasPrefix(prefix) {
            switch plan.kind {
            case .run:
                let mark: PlanDayMarker.Run = plan.status == .done ? .done : .planned
                if out[plan.date, default: PlanDayMarker()].run != .done { out[plan.date, default: PlanDayMarker()].run = mark }
            case .rest:
                out[plan.date, default: PlanDayMarker()].rest = true
            case .strength, nil:
                continue
            }
        }
        return out
    }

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
