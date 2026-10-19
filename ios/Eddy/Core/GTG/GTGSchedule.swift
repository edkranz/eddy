import Foundation
import UserNotifications

/// How a GTG program's prompts follow the sets actually logged (`gtg_programs.schedule_mode`, notifications spec §9.8).
enum GTGScheduleMode: String, CaseIterable, Codable, Sendable {
    /// The next prompt one interval after the last logged set (the default).
    case rest
    /// Keep the day's target and re-space the sets still to do evenly to the window end.
    case fitWindow = "fit_window"
}

/// One local day of a program's prompts.
struct GTGDaySchedule: Equatable, Sendable {
    /// The day's prompts, ascending (past ones included; callers filter by time).
    var prompts: [Date]
    /// Prompts the window's wall-clock grid gives that day (`GTGStats.dailyTarget`).
    var target: Int
    /// Done sets that day.
    var done: Int
    /// fit_window only: sets of the target that no longer fit at the minimum spacing.
    var short: Int

    static let empty = GTGDaySchedule(prompts: [], target: 0, done: 0, short: 0)
}

/// One local day's state at a moment (spec §4 D): the prompt waiting for an answer, the prompts still to come and how
/// many sets still fit. The server's `gtgDayState` is the same algorithm (shared fixture `states`).
struct GTGDayState: Equatable, Sendable {
    /// The on-time projection (`GTGSchedule.day`), unchanged.
    var schedule: GTGDaySchedule
    /// The earliest delivered prompt after the latest answer, while the window is open: it holds until answered.
    var due: Date?
    /// Prompts after now; while one is due, re-anchored as if it were answered now.
    var upcoming: [Date]
    /// Sets that can still happen today at the current timing (a due prompt counts as answerable now), ≤ planned − done.
    var stillFit: Int
    /// fit_window: sets that no longer fit, re-anchored while a prompt is due.
    var short: Int

    /// The window's grid count (the daily target).
    var planned: Int { schedule.target }
    var done: Int { schedule.done }

    static let empty = GTGDayState(schedule: .empty, due: nil, upcoming: [], stillFit: 0, short: 0)
}

/// The adaptive GTG schedule (notifications spec §9.8). Pure. The server runs the same algorithm
/// (`backend/src/engine/gtg-schedule.ts`) for its prompt projection; `GTGScheduleTests` and the backend's
/// `gtg-schedule.test.ts` both run `EddyTests/Fixtures/gtg-schedule-cases.json`. Change both and the fixture together.
enum GTGSchedule {
    /// `min_spacing_min` bounds and default (the server validates the same range).
    static let minSpacingRange = 10...240
    static let defaultMinSpacingMin = 30

    private static let minuteMs = 60_000

    /// The wall-clock grid on the local day starting at `day`: window start, +interval … ≤ window end. Nonexistent DST
    /// wall times are skipped; repeated ones fire once (first occurrence). Empty on a day the program does not run.
    static func grid(_ program: GTGProgramSnapshot, day: Date, calendar: Calendar) -> [Date] {
        guard program.weekdays.contains(NotificationScheduler.isoWeekday(calendar.component(.weekday, from: day))),
              let start = NotificationScheduler.minutes(fromHHMM: program.windowStart),
              let stop = NotificationScheduler.minutes(fromHHMM: program.windowEnd),
              stop > start, program.intervalMin > 0 else { return [] }
        return stride(from: start, through: stop, by: program.intervalMin).compactMap {
            NotificationScheduler.wallClock($0, on: day, calendar: calendar)
        }
    }

    /// One local day's prompts (`day` is its start in `calendar`'s time zone), given that day's answers: the program's
    /// done or skipped sets from any source.
    ///
    /// - No answer yet that day: the wall-clock grid, in both modes.
    /// - `rest`: one interval after the latest answer, then every interval, inside [window start, window end]. Nothing
    ///   once the target is done.
    /// - `fitWindow`: the sets still to do (target − done) spread evenly from the latest answer (or the window start, if
    ///   it came before the window) to the window end, the last one at the window end; never closer than
    ///   min(`minSpacingMin`, interval); `short` counts the sets that no longer fit. Nothing once the target is done.
    ///
    /// Anchored prompts are floored to the whole minute; their window bounds follow `PlanTime.instant` (a DST-gap time
    /// moves forward) and spacing is real elapsed time.
    static func day(_ program: GTGProgramSnapshot, day: Date, calendar: Calendar, answers: [GTGSetSnapshot]) -> GTGDaySchedule {
        let grid = Self.grid(program, day: day, calendar: calendar)
        guard !grid.isEmpty else { return .empty }
        let target = grid.count
        let done = answers.filter { $0.status == .done }.count
        let localDate = DayKey.string(day, timeZone: calendar.timeZone)
        guard let latest = answers.map(\.at).max(),
              let openDate = PlanTime.instant(date: localDate, startTime: program.windowStart, timeZone: calendar.timeZone),
              let closeDate = PlanTime.instant(date: localDate, startTime: program.windowEnd, timeZone: calendar.timeZone)
        else { return GTGDaySchedule(prompts: grid, target: target, done: done, short: 0) }
        let anchor = milliseconds(latest)
        let open = milliseconds(openDate)
        let close = milliseconds(closeDate)

        switch program.scheduleMode {
        case .rest:
            // The day's GTG is done: no prompt for a set past the target.
            guard done < target else { return GTGDaySchedule(prompts: [], target: target, done: done, short: 0) }
            let step = program.intervalMin * minuteMs
            var prompts: [Date] = []
            var k = 1
            while true {
                let t = floorToMinute(anchor + k * step)
                if t > close { break }
                if t >= open { prompts.append(Self.instant(ms: t)) }
                k += 1
            }
            return GTGDaySchedule(prompts: prompts, target: target, done: done, short: 0)
        case .fitWindow:
            let remaining = target - done
            guard remaining > 0 else { return GTGDaySchedule(prompts: [], target: target, done: done, short: 0) }
            let from = max(anchor, open)
            let span = close - from
            guard span > 0 else { return GTGDaySchedule(prompts: [], target: target, done: done, short: remaining) }
            let gap = effectiveMinSpacing(program) * minuteMs
            var prompts: [Date] = []
            if span >= remaining * gap {
                for k in 1...remaining { prompts.append(Self.instant(ms: floorToMinute(from + (k * span) / remaining))) }
            } else {
                var k = 1
                while from + k * gap <= close {
                    prompts.append(Self.instant(ms: floorToMinute(from + k * gap)))
                    k += 1
                }
            }
            return GTGDaySchedule(prompts: prompts, target: target, done: done, short: remaining - prompts.count)
        }
    }

    /// One local day's state at `now` (`answers` are that day's answers up to now). `isDelivered` says whether a projected
    /// prompt was actually sent: holds, pauses and an open workout are the caller's (`NotificationScheduler.isDelivered`).
    static func dayState(_ program: GTGProgramSnapshot, day: Date, calendar: Calendar, answers: [GTGSetSnapshot],
                         now: Date, isDelivered: (Date) -> Bool = { _ in true }) -> GTGDayState {
        let schedule = Self.day(program, day: day, calendar: calendar, answers: answers)
        guard schedule.target > 0 else { return .empty }
        let localDate = DayKey.string(day, timeZone: calendar.timeZone)
        let latest = answers.map(\.at).max() ?? .distantPast
        var due: Date?
        if let close = PlanTime.instant(date: localDate, startTime: program.windowEnd, timeZone: calendar.timeZone), now <= close {
            due = schedule.prompts.first { $0 <= now && $0 > latest && isDelivered($0) }
        }
        let anchored = due == nil ? schedule : Self.day(program, day: day, calendar: calendar,
            answers: answers + [GTGSetSnapshot(programId: program.id, reps: 0, status: .done, at: now)])
        let upcoming = anchored.prompts.filter { $0 > now }
        let stillFit = min((due == nil ? 0 : 1) + upcoming.count, max(0, schedule.target - schedule.done))
        return GTGDayState(schedule: schedule, due: due, upcoming: upcoming, stillFit: stillFit, short: anchored.short)
    }

    /// fit_window's floor: the stored minimum (clamped to its range), or the interval when that is shorter.
    static func effectiveMinSpacing(_ program: GTGProgramSnapshot) -> Int {
        min(clampedMinSpacing(program.minSpacingMin), program.intervalMin)
    }

    static func clampedMinSpacing(_ minutes: Int) -> Int {
        min(max(minutes, minSpacingRange.lowerBound), minSpacingRange.upperBound)
    }

    // MARK: Answers (notifications §9.3)

    /// Does an answer to the prompt at `promptAt`, logged at `at`, answer a prompt that `other` (a live set of the same
    /// program) already answered? Every logged set restarts the adaptive schedule, so a prompt can only be answered
    /// until the next set is logged. Same rule as the server's `gtgAnswersConflict` (sync rejects the later one).
    static func answersConflict(promptAt: Date, at: Date, otherPromptAt: Date?, otherAt: Date) -> Bool {
        guard let otherPromptAt else { return promptAt <= otherAt && otherAt <= at }
        return otherPromptAt <= at && promptAt <= otherAt
    }

    /// Identifiers of GTG prompts (delivered, or snoozes still pending) that a set logged at or after their prompt made
    /// stale, on this device or synced from another: every one of their programs has such a set. Prompts without a
    /// `prompt_at` (the debug test prompt) are never stale.
    static func staleIdentifiers(_ requests: [UNNotificationRequest], sets: [GTGSetSnapshot]) -> [String] {
        requests.compactMap { request in
            let info = request.content.userInfo
            guard NotificationIdentifiers.isGTG(request.identifier),
                  let programs = GTGNotificationContent.programs(from: info), !programs.isEmpty,
                  let promptAt = GTGNotificationContent.promptAt(from: info) else { return nil }
            let stale = programs.allSatisfy { item in sets.contains { $0.programId == item.programId && $0.at >= promptAt } }
            return stale ? request.identifier : nil
        }
    }

    // MARK: Integer milliseconds, as the server computes them

    private static func milliseconds(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func instant(ms: Int) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    private static func floorToMinute(_ ms: Int) -> Int {
        ms - ((ms % minuteMs) + minuteMs) % minuteMs
    }
}
