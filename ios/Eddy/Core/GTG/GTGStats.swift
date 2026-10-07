import Foundation

struct GTGSetSnapshot: Equatable, Sendable {
    let programId: UUID
    let reps: Int
    let status: GTGSetStatus
    let at: Date
}

extension GTGSet {
    var snapshot: GTGSetSnapshot { GTGSetSnapshot(programId: programId, reps: reps, status: statusValue, at: at) }
}

struct GTGDaySummary: Equatable, Identifiable, Sendable {
    var id: String { date }
    let date: String      // YYYY-MM-DD local
    let sets: Int
    let reps: Int
    let skipped: Int
}

enum GTGStats {
    static func localDateString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Newest first; `programId == nil` sums across programs.
    static func daySummaries(_ sets: [GTGSetSnapshot], programId: UUID?, now: Date, days: Int, timeZone: TimeZone) -> [GTGDaySummary] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let own = sets.filter { programId == nil || $0.programId == programId }
        let grouped = Dictionary(grouping: own) { localDateString($0.at, calendar: calendar) }
        let today = calendar.startOfDay(for: now)
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = localDateString(day, calendar: calendar)
            let onDay = grouped[key] ?? []
            let done = onDay.filter { $0.status == .done }
            return GTGDaySummary(date: key, sets: done.count, reps: done.reduce(0) { $0 + $1.reps },
                                 skipped: onDay.count - done.count)
        }
    }

    static func today(_ sets: [GTGSetSnapshot], programId: UUID?, now: Date, timeZone: TimeZone) -> GTGDaySummary {
        daySummaries(sets, programId: programId, now: now, days: 1, timeZone: timeZone)[0]
    }

    /// How far ahead the next prompt is looked for: a week, so a program paused or held for days, or one that runs on
    /// a single weekday, still shows when it prompts next.
    static let nextPromptLookahead: TimeInterval = 8 * 86_400

    /// The next prompt the schedule would actually send: the adaptive schedule from the sets logged so far (`sets`,
    /// §9.8), a manual pause (`pausedUntil`), holds before planned sessions (`holds`, from `GTGHoldPlanner.windows`) and
    /// a live workout's suppression (`suppressUntil`) all count, as in `NotificationScheduler.prompts`.
    static func nextPrompt(for programs: [GTGProgramSnapshot], now: Date, timeZone: TimeZone,
                           holds: [UUID: [DateInterval]] = [:], suppressUntil: Date? = nil,
                           sets: [GTGSetSnapshot] = []) -> Date? {
        NotificationScheduler.prompts(for: programs, from: now, timeZone: timeZone, horizon: nextPromptLookahead, limit: 1,
                                      suppressUntil: suppressUntil, holds: holds, sets: sets).first?.fireDate
    }

    /// Today's prompts by the program's window: its implicit daily target (0 on a day it does not run). Holds and
    /// pauses do not lower it.
    static func dailyTarget(_ program: GTGProgramSnapshot, now: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return GTGSchedule.grid(program, day: calendar.startOfDay(for: now), calendar: calendar).count
    }

    /// Today's adaptive schedule for one program (§9.8) from its sets logged today (`sets` may hold other programs and
    /// days): the prompts, the target, the sets done and, for fit_window, the sets that no longer fit.
    static func daySchedule(_ program: GTGProgramSnapshot, sets: [GTGSetSnapshot], now: Date, timeZone: TimeZone) -> GTGDaySchedule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = localDateString(now, calendar: calendar)
        let answers = sets.filter { $0.programId == program.id && localDateString($0.at, calendar: calendar) == today }
        return GTGSchedule.day(program, day: calendar.startOfDay(for: now), calendar: calendar, answers: answers)
    }

    /// Notifications §9.7: the programs the Today card shows: those that run today and are not paused past the end of
    /// today's window ("Pause until tomorrow" hides a program for the rest of the day; a pause that ends sooner shows).
    static func dueToday(_ programs: [GTGProgramSnapshot], now: Date, timeZone: TimeZone) -> [GTGProgramSnapshot] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: now)
        return programs.filter { program in
            guard dailyTarget(program, now: now, timeZone: timeZone) > 0 else { return false }
            guard let paused = program.pausedUntil, paused > now else { return true }
            guard let end = NotificationScheduler.minutes(fromHHMM: program.windowEnd),
                  let close = NotificationScheduler.wallClock(end, on: day, calendar: calendar) else { return false }
            return paused <= close
        }
    }

    /// The countdown to the next prompt: "42:05", "1:02:05"; "0:00" once it is due.
    static func countdown(to date: Date, now: Date) -> String {
        let total = max(0, Int(date.timeIntervalSince(now).rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}

extension GTGScheduleInput {
    /// The next prompt for `programIds` (all programs when nil) from the adaptive schedule (§9.8: today's logged sets),
    /// honouring pauses, holds and an open workout or guided session (`activeWorkoutStartedAt`), so the Today card, the
    /// GTG Live Activity and the GTG screens show the time the pending notifications really use.
    func nextPrompt(now: Date, programIds: Set<UUID>? = nil) -> Date? {
        let chosen = programIds.map { ids in programs.filter { ids.contains($0.id) } } ?? programs
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: activeWorkoutStartedAt, now: now,
                                                           timeZone: timeZone)
        return GTGStats.nextPrompt(for: chosen, now: now, timeZone: timeZone,
                                   holds: GTGHoldPlanner.windows(holds(now: now)), suppressUntil: suppress, sets: recentSets)
    }
}
