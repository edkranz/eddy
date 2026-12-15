import Foundation
import UserNotifications

struct GTGProgramSnapshot: Sendable, Equatable, Identifiable {
    let id: UUID
    let exerciseId: String
    let exerciseName: String
    let repsPerSet: Int
    let windowStart: String      // "HH:MM" local
    let windowEnd: String        // "HH:MM" local
    let intervalMin: Int
    let weekdays: Set<Int>       // ISO 1 = Monday … 7 = Sunday
    /// Notifications §9.4: prompts before this instant are skipped (manual pause).
    var pausedUntil: Date? = nil
    /// Notifications §9.8: how prompts follow the sets actually logged (`GTGSchedule.day`).
    var scheduleMode: GTGScheduleMode = .rest
    /// fit_window's minimum spacing in minutes (the interval, if shorter).
    var minSpacingMin: Int = GTGSchedule.defaultMinSpacingMin
    /// Local days (YYYY-MM-DD) the athlete started the program by hand although its weekdays skip them (issue #77).
    var extraDays: Set<String> = []
    /// Local days (YYYY-MM-DD) the athlete ended the program by hand although its weekdays include them.
    var offDays: Set<String> = []

    /// Whether the program runs on the local day starting at `day`: its weekdays, then a manual start or end of that day.
    func runs(on day: Date, calendar: Calendar) -> Bool {
        let date = DayKey.string(day, calendar: calendar)
        if offDays.contains(date) { return false }
        if extraDays.contains(date) { return true }
        return weekdays.contains(NotificationScheduler.isoWeekday(calendar.component(.weekday, from: day)))
    }
}

struct GTGPrompt: Sendable, Equatable {
    let fireDate: Date
    let programIDs: [UUID]
}

/// Pure GTG schedule computation. No UserNotifications, no SwiftData.
enum NotificationScheduler {
    /// Default rolling window refilled on app open and background refresh (spec §10: 2–3 days); the user's
    /// `notifications.gtg.horizon_h` overrides it.
    static let horizon: TimeInterval = 72 * 3600
    /// Hard cap for GTG requests; iOS keeps only the 64 soonest pending requests (`NotificationBudget`).
    static let maxGTGRequests = NotificationBudget.maxGTGPrompts
    /// Total pending requests we allow ourselves, leaving 4 spare.
    static let maxPendingTotal = NotificationBudget.maxPendingTotal
    /// An "active" workout older than this is treated as abandoned and does not suppress prompts.
    static let staleWorkoutAfter: TimeInterval = 4 * 3600

    static func minutes(fromHHMM string: String) -> Int? {
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func hhmm(fromMinutes minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Calendar weekday (1 = Sunday) → ISO weekday (1 = Monday … 7 = Sunday).
    static func isoWeekday(_ calendarWeekday: Int) -> Int {
        ((calendarWeekday + 5) % 7) + 1
    }

    /// GTG's share when nothing else is scheduled this run (`NotificationBudget` splits it with reminders and notes).
    static func budget(otherPending: Int) -> Int {
        NotificationBudget.allocate(pendingOutsideScheduler: otherPending, wantedReminders: 0, wantedHoldNotes: 0).gtgPrompts
    }

    /// While a (non-stale) workout is active, suppress prompts until the next local midnight.
    static func suppressUntil(activeWorkoutStartedAt started: Date?, now: Date, timeZone: TimeZone) -> Date? {
        guard let started, now.timeIntervalSince(started) < staleWorkoutAfter else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }

    /// The instant of local wall time `minute` on `day`, or nil when that time does not exist (DST gap).
    /// Repeated times resolve to their first occurrence.
    static func wallClock(_ minute: Int, on day: Date, calendar: Calendar) -> Date? {
        let hour = minute / 60
        let min = minute % 60
        guard let date = calendar.date(bySettingHour: hour, minute: min, second: 0, of: day,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first,
                                       direction: .forward) else { return nil }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        guard parts.hour == hour, parts.minute == min, calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    /// Every program's adaptive prompts (`GTGSchedule.day`, notifications §9.8) after `now` and before `now + horizon`,
    /// merged per instant. `sets`: the programs' live GTG sets of at least the current local day (done or skipped, any
    /// source); a day without sets is the window's wall-clock grid. Pauses, holds and `suppressUntil` drop prompts.
    static func prompts(
        for programs: [GTGProgramSnapshot],
        from now: Date,
        timeZone: TimeZone,
        horizon: TimeInterval = NotificationScheduler.horizon,
        limit: Int = NotificationScheduler.maxGTGRequests,
        suppressUntil: Date? = nil,
        holds: [UUID: [DateInterval]] = [:],
        sets: [GTGSetSnapshot] = []
    ) -> [GTGPrompt] {
        guard limit > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let end = now.addingTimeInterval(horizon)
        let answers = Dictionary(grouping: sets) { answerKey($0.programId, DayKey.string($0.at, calendar: calendar)) }
        var byDate: [Date: Set<UUID>] = [:]
        var day = calendar.startOfDay(for: now)

        while day < end {
            let date = DayKey.string(day, calendar: calendar)
            for program in programs {
                let schedule = GTGSchedule.day(program, day: day, calendar: calendar,
                                               answers: answers[answerKey(program.id, date)] ?? [])
                for fire in schedule.prompts where fire > now && fire < end
                    && isDelivered(program, at: fire, holds: holds, suppressUntil: suppressUntil) {
                    byDate[fire, default: []].insert(program.id)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            // A day's prompts fall on that day, so once `limit` prompts lie before the next day starts no later day
            // can change the result (`nextPrompt` asks for 1 over 8 days, every redraw).
            if byDate.count >= limit, let last = byDate.keys.sorted().dropFirst(limit - 1).first, last < next { break }
            day = next
        }

        return byDate.keys.sorted().prefix(limit).map { date in
            GTGPrompt(fireDate: date, programIDs: byDate[date, default: []].sorted { $0.uuidString < $1.uuidString })
        }
    }

    /// What notifications actually schedule (spec §4 D): per program and local day, the next prompt it would deliver,
    /// and nothing on a day where a prompt is due (unanswered), so no new countdown starts while one waits. Later days
    /// still get their first prompt. Merged per instant like `prompts`, which stays the full on-time projection.
    static func deliverable(
        for programs: [GTGProgramSnapshot],
        from now: Date,
        timeZone: TimeZone,
        horizon: TimeInterval = NotificationScheduler.horizon,
        limit: Int = NotificationScheduler.maxGTGRequests,
        suppressUntil: Date? = nil,
        holds: [UUID: [DateInterval]] = [:],
        sets: [GTGSetSnapshot] = []
    ) -> [GTGPrompt] {
        guard limit > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let end = now.addingTimeInterval(horizon)
        let answers = Dictionary(grouping: sets.filter { $0.at <= now }) { answerKey($0.programId, DayKey.string($0.at, calendar: calendar)) }
        var byDate: [Date: Set<UUID>] = [:]
        var day = calendar.startOfDay(for: now)

        while day < end {
            let date = DayKey.string(day, calendar: calendar)
            for program in programs {
                let state = GTGSchedule.dayState(program, day: day, calendar: calendar,
                                                 answers: answers[answerKey(program.id, date)] ?? [], now: now) {
                    isDelivered(program, at: $0, holds: holds, suppressUntil: suppressUntil)
                }
                guard state.due == nil, let fire = state.upcoming.first(where: {
                    $0 < end && isDelivered(program, at: $0, holds: holds, suppressUntil: suppressUntil)
                }) else { continue }
                byDate[fire, default: []].insert(program.id)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            if byDate.count >= limit, let last = byDate.keys.sorted().dropFirst(limit - 1).first, last < next { break }
            day = next
        }

        return byDate.keys.sorted().prefix(limit).map { date in
            GTGPrompt(fireDate: date, programIDs: byDate[date, default: []].sorted { $0.uuidString < $1.uuidString })
        }
    }

    private static func answerKey(_ programId: UUID, _ date: String) -> String {
        programId.uuidString + "|" + date
    }
}

extension NotificationScheduler {
    /// A manual pause or a hold before a planned session (§9.4, §9.5) covers `date` for `program`. Holds drop only
    /// the held program's share of a merged prompt.
    static func isHeld(_ program: GTGProgramSnapshot, at date: Date, holds: [UUID: [DateInterval]]) -> Bool {
        if let paused = program.pausedUntil, date < paused { return true }
        return holds[program.id]?.contains { $0.start <= date && date < $0.end } ?? false
    }

    /// Whether a projected prompt is sent: not inside a live workout's suppression, a manual pause or a hold. A prompt
    /// that is not sent is never "due" (spec §4 D).
    static func isDelivered(_ program: GTGProgramSnapshot, at fire: Date, holds: [UUID: [DateInterval]],
                            suppressUntil: Date?) -> Bool {
        (suppressUntil.map { fire >= $0 } ?? true) && !isHeld(program, at: fire, holds: holds)
    }

    /// Notifications §9.2: when a snooze of `programs` tapped at `now` should fire, or nil when it would add
    /// nothing: a regular prompt for one of them comes within `snoozeMin + 5` minutes, the snooze lands in a hold or
    /// a pause, or it lands after every program's window end plus half its interval.
    static func snoozeFireDate(for programs: [GTGProgramSnapshot], now: Date, snoozeMin: Int, timeZone: TimeZone,
                               holds: [UUID: [DateInterval]] = [:], sets: [GTGSetSnapshot] = []) -> Date? {
        guard !programs.isEmpty, snoozeMin > 0 else { return nil }
        let fire = now.addingTimeInterval(Double(snoozeMin) * 60)
        // A due prompt holds (spec §4 D): only a prompt that would actually be sent next counts as coming soon.
        let soon = deliverable(for: programs, from: now, timeZone: timeZone, horizon: Double(snoozeMin + 5) * 60, limit: 1,
                               holds: holds, sets: sets)
        guard soon.isEmpty else { return nil }
        guard !programs.contains(where: { isHeld($0, at: fire, holds: holds) }) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: fire)
        let stillInWindow = programs.contains { program in
            guard let end = minutes(fromHHMM: program.windowEnd), let close = wallClock(end, on: day, calendar: calendar)
            else { return false }
            return fire <= close.addingTimeInterval(Double(program.intervalMin) * 30)
        }
        return stillInWindow ? fire : nil
    }
}

extension GTGProgram {
    func snapshot(exerciseName: String, dayOverride: GTGDayOverrides.Mode? = nil, day: String? = nil) -> GTGProgramSnapshot {
        var snapshot = GTGProgramSnapshot(id: id, exerciseId: exerciseId, exerciseName: exerciseName, repsPerSet: repsPerSet,
                           windowStart: windowStart, windowEnd: windowEnd, intervalMin: intervalMin,
                           weekdays: Set(weekdays), pausedUntil: pausedUntil, scheduleMode: scheduleModeValue,
                           minSpacingMin: minSpacingMin)
        if let day, let dayOverride {
            switch dayOverride {
            case .start: snapshot.extraDays = [day]
            case .end: snapshot.offDays = [day]
            }
        }
        return snapshot
    }

    /// The snapshot for local day `day` with that day's "Start/End for today" choice applied, as the schedule and the
    /// Live Activity see it.
    func todaySnapshot(exerciseName: String, day: String) -> GTGProgramSnapshot {
        snapshot(exerciseName: exerciseName, dayOverride: GTGDayOverrides.mode(id, day: day), day: day)
    }

    /// Changes whenever anything that affects scheduling changes (used by `.onChange`).
    var scheduleSignature: String {
        "\(id.uuidString)|\(updatedAt.timeIntervalSince1970)|\(active)|\(deletedAt != nil)|\(pausedUntil?.timeIntervalSince1970 ?? 0)"
    }

    /// The manual pause, when it has not ended yet.
    func activePause(now: Date = .now) -> Date? {
        guard let pausedUntil, pausedUntil > now else { return nil }
        return pausedUntil
    }
}

// MARK: Weekend max-test reminder

extension NotificationScheduler {
    /// Where the weekend reminder fires: Saturday (Foundation's weekday 7) at 09:00 local.
    static let weekendMaxTestWeekday = 7
    static let weekendMaxTestHour = 9

    /// Spec §6 (#16 - Max test reminders): one notification at Saturday 09:00 local (today's, while it is still before
    /// 09:00) when a max test is due: `dueLifts`, lifts the athlete opted into, and `dueGTG`, GTG programs, both as
    /// exercise ids. An item a plan dated that Saturday or the Sunday after already covers is left out, and when every
    /// due item is covered there is no reminder. A lift is covered by a set marked as a max test; a GTG program also by
    /// an item noted "Max test" (how the coach schedules it). Skipped plans cover nothing. `names` (exercise id to name)
    /// is for the text. Pure: the caller decides whether the setting, permission and device allow it.
    static func weekendMaxTestRequest(dueLifts: [String], dueGTG: [String], plans: [ReminderPlan], now: Date,
                                      calendar: Calendar, names: [String: String] = [:]) -> UNNotificationRequest? {
        guard !dueLifts.isEmpty || !dueGTG.isEmpty, let fire = weekendMaxTestFireDate(after: now, calendar: calendar) else { return nil }
        let saturday = DayKey.string(fire, calendar: calendar)
        let weekend: Set<String> = [saturday, TodayPlanner.addDays(saturday, 1)]
        let covering = plans.filter { weekend.contains($0.date) && $0.status != .skipped }
        let tested = covering.reduce(into: Set<String>()) { $0.formUnion($1.maxTestExerciseIds) }
        let noted = covering.reduce(into: Set<String>()) { $0.formUnion($1.maxTestNotedExerciseIds) }
        var wanted: [String] = []
        for id in dueLifts where !tested.contains(id) && !wanted.contains(id) { wanted.append(id) }
        for id in dueGTG where !tested.contains(id) && !noted.contains(id) && !wanted.contains(id) { wanted.append(id) }
        guard !wanted.isEmpty else { return nil }

        let labels = wanted.map { names[$0] ?? $0 }
        let content = UNMutableNotificationContent()
        content.title = labels.count == 1 ? "Max test due" : "Max tests due"
        content.body = "\(naturalList(labels)) \(labels.count == 1 ? "is" : "are") due for a max test."
        content.sound = .default
        content.threadIdentifier = "maxtest"
        content.interruptionLevel = .active
        return UNNotificationRequest(identifier: NotificationIdentifiers.maxTestWeekend, content: content,
                                     trigger: WorkoutReminderScheduler.calendarTrigger(at: fire, timeZone: calendar.timeZone))
    }

    /// The coming Saturday 09:00 in `calendar`'s zone (today's while it is still before 09:00).
    static func weekendMaxTestFireDate(after now: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: weekendMaxTestHour, minute: 0, weekday: weekendMaxTestWeekday),
                          matchingPolicy: .nextTime)
    }

    /// Plans from today this many days ahead can matter to the reminder: the coming Saturday is at most 7 days away
    /// and the Sunday after it one more.
    static let weekendLookaheadDays = 8

    /// "A", "A and B", "A, B and C".
    private static func naturalList(_ items: [String]) -> String {
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}
