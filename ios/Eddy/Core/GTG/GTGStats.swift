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

/// Today's GTG for a set of programs (`GTGStats.today`).
struct GTGTodayStatus: Equatable, Sendable {
    /// The next prompt, only when it is today; nil once there is none left today, and while a prompt is due.
    var nextPrompt: Date?
    /// Spec §4 D: the earliest prompt still waiting for an answer (it holds until a set or a skip answers it).
    var dueSince: Date? = nil
    /// Every program that runs today is done for the day: its target reached or no more sets fit today. False when
    /// none of them runs today.
    var isDone = false
    /// Every program that runs today has today's target in. Only then is the day "Done for today": a day over short of
    /// its target (the window closed, or the last set came too late for another) has no more prompts, and that is all.
    var targetMet = false
}

enum GTGStats {
    /// Newest first; `programId == nil` sums across programs.
    static func daySummaries(_ sets: [GTGSetSnapshot], programId: UUID?, now: Date, days: Int, timeZone: TimeZone) -> [GTGDaySummary] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let own = sets.filter { programId == nil || $0.programId == programId }
        let grouped = Dictionary(grouping: own) { DayKey.string($0.at, calendar: calendar) }
        let today = calendar.startOfDay(for: now)
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = DayKey.string(day, calendar: calendar)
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
        NotificationScheduler.deliverable(for: programs, from: now, timeZone: timeZone, horizon: nextPromptLookahead, limit: 1,
                                          suppressUntil: suppressUntil, holds: holds, sets: sets).first?.fireDate
    }

    /// The GTG countdown's one rule (Today card, Train → GTG, the program screen, the GTG day Live Activity): the next
    /// prompt only when it falls on today's local date in `timeZone`, never one on a later day ("16:02:11" to
    /// tomorrow's 09:00 once today's sets are in); and whether today's GTG is done. Pauses, holds and `suppressUntil`
    /// count as in `nextPrompt`. Days run midnight to midnight in `timeZone`, so on the next day the countdown to that
    /// day's prompts shows as usual.
    static func today(for programs: [GTGProgramSnapshot], now: Date, timeZone: TimeZone,
                      holds: [UUID: [DateInterval]] = [:], suppressUntil: Date? = nil,
                      sets: [GTGSetSnapshot] = []) -> GTGTodayStatus {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start), end > now else { return .init() }
        let next = NotificationScheduler.deliverable(for: programs, from: now, timeZone: timeZone, horizon: end.timeIntervalSince(now),
                                                     limit: 1, suppressUntil: suppressUntil, holds: holds, sets: sets).first?.fireDate
        let running = programs.map {
            dayState($0, sets: sets, now: now, timeZone: timeZone, holds: holds, suppressUntil: suppressUntil)
        }.filter { $0.planned > 0 }
        let done = !running.isEmpty && running.allSatisfy { $0.stillFit == 0 }
        let met = !running.isEmpty && running.allSatisfy { $0.done >= $0.planned }
        return GTGTodayStatus(nextPrompt: next, dueSince: running.compactMap(\.due).min(), isDone: done, targetMet: met)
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
        let today = DayKey.string(now, calendar: calendar)
        let answers = sets.filter { $0.programId == program.id && DayKey.string($0.at, calendar: calendar) == today }
        return GTGSchedule.day(program, day: calendar.startOfDay(for: now), calendar: calendar, answers: answers)
    }

    /// Today's state for one program at `now` (spec §4 D): its due prompt, the prompts still to come and how many sets
    /// still fit. Holds and `suppressUntil` decide which prompts were delivered, as in `NotificationScheduler.prompts`.
    static func dayState(_ program: GTGProgramSnapshot, sets: [GTGSetSnapshot], now: Date, timeZone: TimeZone,
                         holds: [UUID: [DateInterval]] = [:], suppressUntil: Date? = nil) -> GTGDayState {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = DayKey.string(now, calendar: calendar)
        let answers = sets.filter { $0.programId == program.id && $0.at <= now && DayKey.string($0.at, calendar: calendar) == today }
        return GTGSchedule.dayState(program, day: calendar.startOfDay(for: now), calendar: calendar, answers: answers, now: now) {
            NotificationScheduler.isDelivered(program, at: $0, holds: holds, suppressUntil: suppressUntil)
        }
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
        TimeText.longClock(date.timeIntervalSince(now), rounding: .up)
    }
}

extension GTGScheduleInput {
    /// The next prompt for `programIds` (all programs when nil) from the adaptive schedule (§9.8: today's logged sets),
    /// honouring pauses, holds and an open workout (`activeWorkoutStartedAt`), so the Today card, the GTG Live Activity
    /// and the GTG screens show the time the pending notifications really use.
    func nextPrompt(now: Date, programIds: Set<UUID>? = nil) -> Date? {
        let chosen = programIds.map { ids in programs.filter { ids.contains($0.id) } } ?? programs
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: activeWorkoutStartedAt, now: now,
                                                           timeZone: timeZone)
        return GTGStats.nextPrompt(for: chosen, now: now, timeZone: timeZone,
                                   holds: heldWindows(now: now), suppressUntil: suppress, sets: recentSets)
    }

    /// Each program's state today (`GTGStats.dayState`: due prompt, still fit), with the same pauses, holds and
    /// workout as `today`.
    func dayStates(now: Date, programIds: Set<UUID>? = nil) -> [UUID: GTGDayState] {
        let chosen = programIds.map { ids in programs.filter { ids.contains($0.id) } } ?? programs
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: activeWorkoutStartedAt, now: now,
                                                           timeZone: timeZone)
        let holds = heldWindows(now: now)
        return Dictionary(uniqueKeysWithValues: chosen.map {
            ($0.id, GTGStats.dayState($0, sets: recentSets, now: now, timeZone: timeZone, holds: holds, suppressUntil: suppress))
        })
    }

    /// `GTGStats.today` for `programIds` (all programs when nil), with the same pauses, holds and workout as
    /// `nextPrompt`: what every GTG surface shows as the countdown, or "done for today".
    func today(now: Date, programIds: Set<UUID>? = nil) -> GTGTodayStatus {
        let chosen = programIds.map { ids in programs.filter { ids.contains($0.id) } } ?? programs
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: activeWorkoutStartedAt, now: now,
                                                           timeZone: timeZone)
        return GTGStats.today(for: chosen, now: now, timeZone: timeZone, holds: heldWindows(now: now),
                              suppressUntil: suppress, sets: recentSets)
    }
}
