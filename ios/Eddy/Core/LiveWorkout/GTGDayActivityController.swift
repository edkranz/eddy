import ActivityKit
import Foundation

/// The grease-the-groove day Live Activity (notifications spec §9.6). Starting one needs the app in the foreground,
/// so it starts when the app becomes active inside an active program's window today; it is updated after every GTG
/// log and reschedule, hidden while a workout runs, and ended when the day's last window closes. It counts down to
/// today's prompts only (`GTGStats.today`): once today's GTG is done it shows the day's summary until the window
/// closes (a deleted set brings the countdown back), never a countdown to a later day. With
/// `gtg.pause_on_rest_days` on, a rest day has none.
@MainActor
final class GTGDayActivityController {
    private(set) var activityId: String?
    private var date: String?
    /// What the activity shows (requested or last updated): an equal state is not sent again.
    private var lastSent: GTGDayAttributes.ContentState?
    /// The last queued ActivityKit call; each waits for the one before, so they reach iOS in order.
    private var queue: Task<Void, Never>?
    var isEnabled: @MainActor () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }
    var client: LiveActivityClient<GTGDayAttributes> = .live
    static let maxPrograms = 3

    /// Today's first window start and last window end over the programs that prompt today, or nil.
    static func window(programs: [GTGProgramSnapshot], now: Date, timeZone: TimeZone) -> DateInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: now)
        let weekday = NotificationScheduler.isoWeekday(calendar.component(.weekday, from: day))
        let bounds = programs.filter { $0.weekdays.contains(weekday) }.compactMap { program -> (Date, Date)? in
            guard let start = NotificationScheduler.minutes(fromHHMM: program.windowStart),
                  let end = NotificationScheduler.minutes(fromHHMM: program.windowEnd),
                  let from = NotificationScheduler.wallClock(start, on: day, calendar: calendar),
                  let to = NotificationScheduler.wallClock(end, on: day, calendar: calendar), to > from else { return nil }
            return (from, to)
        }
        guard let first = bounds.map({ $0.0 }).min(), let last = bounds.map({ $0.1 }).max() else { return nil }
        return DateInterval(start: first, end: last)
    }

    static func state(input: GTGScheduleInput, now: Date) -> GTGDayAttributes.ContentState {
        let holds = input.holds(now: now)
        // The programs the Today card shows: one that does not run today, or is paused for the rest of it, has no counter.
        let duePrograms = GTGStats.dueToday(input.programs, now: now, timeZone: input.timeZone)
        let due = Set(duePrograms.map(\.id))
        let dayStates = input.dayStates(now: now, programIds: due)
        let programs = duePrograms.prefix(maxPrograms).map { program in
            let today = GTGStats.today(input.recentSets, programId: program.id, now: now, timeZone: input.timeZone)
            let target = GTGStats.dailyTarget(program, now: now, timeZone: input.timeZone)
            return GTGDayAttributes.Program(id: program.id.wireString, name: program.exerciseName, repsPerSet: program.repsPerSet,
                                            setsToday: today.sets, repsToday: today.reps,
                                            targetSets: target > 0 ? target : nil, stillFit: dayStates[program.id]?.stillFit)
        }
        let today = input.today(now: now, programIds: due)
        let current = holds.filter { $0.interval.contains(now) }.max { $0.interval.end < $1.interval.end }
        var state = GTGDayAttributes.ContentState(
            programs: Array(programs), nextPromptAt: today.nextPrompt, heldUntil: current?.interval.end,
            holdReason: current.map { "\($0.planName) at \($0.startsAt.eddyTime(in: input.timeZone))" }, finishedSummary: nil,
            dueSince: today.dueSince)
        if today.isDone { state.finish(targetMet: today.targetMet) }
        return state
    }

    /// Starts (only when `canStart`: foreground, no workout, the setting and iOS allow it), updates or ends the
    /// activity for today.
    func refresh(input: GTGScheduleInput, now: Date, canStart: Bool, allowed: Bool) {
        let today = DayKey.string(now, timeZone: input.timeZone)
        // A rest day with `pause_on_rest_days` on has no GTG day activity (rest-and-run spec §5).
        // Only today's programs (`GTGStats.dueToday`) open the day: none due, no activity.
        let due = GTGStats.dueToday(input.programs, now: now, timeZone: input.timeZone)
        guard allowed, !due.isEmpty, !input.pausesForRest(on: today),
              let window = Self.window(programs: due, now: now, timeZone: input.timeZone)
        else { endAll(); return }
        forgetIfNotLive()
        if activityId != nil, date != today { endAll() }
        var state = Self.state(input: input, now: now)
        if now >= window.end {
            guard let id = activityId else { return }
            // Normally finished already (no prompt left): only a day with no program due today gets here unfinished.
            if state.finishedSummary == nil { state.finish(targetMet: false) }
            activityId = nil
            date = nil
            lastSent = nil
            let content = ActivityContent(state: state, staleDate: nil)
            enqueue { client in await client.end(id, content, .default) }
            return
        }
        // Stale when the hold ends or the next prompt is due, so the widget redraws: the countdown starts, or turns
        // into "Prompt due". A due prompt already shows "Due" and holds until an answer, and a finished day has nothing
        // to redraw for.
        let content = ActivityContent(state: state, staleDate: state.finishedSummary == nil && state.dueSince == nil
                                          ? state.heldUntil ?? state.nextPromptAt : nil)
        if let id = activityId {
            guard state != lastSent else { return }
            lastSent = state
            Perf.event("liveActivity.update")
            enqueue { client in await client.update(id, content) }
        } else if canStart, now >= window.start, state.finishedSummary == nil, isEnabled() {
            // Not started for a day that is already done: there is nothing left to count down to.
            activityId = try? client.request(GTGDayAttributes(date: today, timezone: input.timeZone.identifier), content)
            date = activityId == nil ? nil : today
            lastSent = activityId == nil ? nil : state
        }
    }

    /// Adopts today's activity after a launch or on activation, and ends any other (ended ones are left to their
    /// dismissal policy: yesterday's "Today: 9 sets" stays until iOS removes it).
    func reconcile(today: String) {
        let live = client.activities().filter(\.isLive)
        let keep = live.last { $0.attributes.date == today }?.id
        if keep != activityId { lastSent = nil }
        activityId = keep
        date = keep == nil ? nil : today
        let ending = live.map(\.id).filter { $0 != keep }
        enqueue { client in for id in ending { await client.end(id, nil, .immediate) } }
    }

    /// A workout started, the setting was turned off, sign-out, or a new day (`refresh` then starts today's).
    func endAll() {
        // The ids are taken now: listed when the queued call runs, they would include the activity `refresh` starts
        // right after this, and end it too.
        let ids = client.activities().map(\.id)
        guard activityId != nil || !ids.isEmpty else { return }
        activityId = nil
        date = nil
        lastSent = nil
        enqueue { client in for id in ids { await client.end(id, nil, .immediate) } }
    }

    /// The user swiped the activity away, or iOS ended it: forget it, so it can start again from the foreground.
    private func forgetIfNotLive() {
        guard let id = activityId, !client.activities().contains(where: { $0.id == id && $0.isLive }) else { return }
        activityId = nil
        date = nil
        lastSent = nil
    }

    /// Waits for the queued ActivityKit calls.
    func settled() async {
        await queue?.value
    }

    private func enqueue(_ work: @escaping @MainActor (LiveActivityClient<GTGDayAttributes>) async -> Void) {
        let previous = queue
        let client = self.client
        queue = Task { @MainActor in
            await previous?.value
            await work(client)
        }
    }
}

extension GTGDayAttributes.ContentState {
    /// The day is over (its windows closed) or today's GTG is done, no countdown or hold: "Done for today · 9 sets ·
    /// 45 reps" with every target in (`targetMet`), else "Done for today · 3 of 9 planned · 15 reps" (as the Today card).
    mutating func finish(targetMet: Bool) {
        let sets = programs.reduce(0) { $0 + $1.setsToday }
        let reps = programs.reduce(0) { $0 + $1.repsToday }
        let planned = programs.reduce(0) { $0 + ($1.targetSets ?? 0) }
        let count = !targetMet && planned > 0 ? "\(sets) of \(planned) planned" : "\(sets) \(sets == 1 ? "set" : "sets")"
        finishedSummary = "Done for today · \(count) · \(reps) reps"
        self.targetMet = targetMet
        dueSince = nil
        nextPromptAt = nil
        heldUntil = nil
        holdReason = nil
    }
}
