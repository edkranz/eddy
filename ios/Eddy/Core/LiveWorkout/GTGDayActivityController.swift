import ActivityKit
import Foundation

/// The grease-the-groove day Live Activity (notifications spec §9.6). Starting one needs the app in the foreground,
/// so it starts when the app becomes active inside an active program's window today; it is updated after every GTG
/// log and reschedule, hidden while a workout runs, and ended when the day's last window closes.
@MainActor
final class GTGDayActivityController {
    private(set) var activityId: String?
    private var date: String?
    var isEnabled: @MainActor () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }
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
        // Today's programs first (the ones the Today card shows), so the 3 slots go to programs that prompt today.
        let due = Set(GTGStats.dueToday(input.programs, now: now, timeZone: input.timeZone).map(\.id))
        let ordered = input.programs.filter { due.contains($0.id) } + input.programs.filter { !due.contains($0.id) }
        let programs = ordered.prefix(maxPrograms).map { program in
            let today = GTGStats.today(input.recentSets, programId: program.id, now: now, timeZone: input.timeZone)
            let target = GTGStats.dailyTarget(program, now: now, timeZone: input.timeZone)
            return GTGDayAttributes.Program(id: program.id.wireString, name: program.exerciseName, repsPerSet: program.repsPerSet,
                                            setsToday: today.sets, repsToday: today.reps,
                                            targetSets: target > 0 ? target : nil)
        }
        let next = input.nextPrompt(now: now)
        let current = holds.filter { $0.interval.contains(now) }.max { $0.interval.end < $1.interval.end }
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: input.timeZone)
        return GTGDayAttributes.ContentState(
            programs: Array(programs), nextPromptAt: next, heldUntil: current?.interval.end,
            holdReason: current.map { "\($0.planName) at \($0.startsAt.formatted(style))" }, finishedSummary: nil)
    }

    /// Starts (only when `canStart`: foreground, no workout, the setting and iOS allow it), updates or ends the
    /// activity for today.
    func refresh(input: GTGScheduleInput, now: Date, canStart: Bool, allowed: Bool) {
        let today = TodayPlanner.localDateString(now, timeZone: input.timeZone)
        guard allowed, !input.programs.isEmpty, let window = Self.window(programs: input.programs, now: now, timeZone: input.timeZone)
        else { endAll(); return }
        if activityId != nil, date != today { endAll() }
        var state = Self.state(input: input, now: now)
        if now >= window.end {
            guard let id = activityId else { return }
            let sets = state.programs.reduce(0) { $0 + $1.setsToday }
            let reps = state.programs.reduce(0) { $0 + $1.repsToday }
            state.finishedSummary = "Today: \(sets) \(sets == 1 ? "set" : "sets") · \(reps) reps"
            state.nextPromptAt = nil
            activityId = nil
            date = nil
            let content = ActivityContent(state: state, staleDate: nil)
            Task { await Self.end(id, content) }
            return
        }
        // Stale when the hold ends or the next prompt is due, so the widget redraws: the countdown starts, or turns
        // into "Prompt due" until the next update.
        let content = ActivityContent(state: state, staleDate: state.heldUntil ?? state.nextPromptAt)
        if let id = activityId {
            Task { await Self.update(id, content) }
        } else if canStart, now >= window.start, isEnabled() {
            activityId = try? Activity.request(attributes: GTGDayAttributes(date: today, timezone: input.timeZone.identifier),
                                               content: content, pushType: nil).id
            date = activityId == nil ? nil : today
        }
    }

    /// Adopts today's activity after a launch and ends any other.
    func reconcile(today: String) {
        let activities = Self.currentActivities()
        let keep = activities.last { $0.date == today }?.id
        activityId = keep
        date = keep == nil ? nil : today
        let ending = activities.map(\.id).filter { $0 != keep }
        Task { for id in ending { await Self.end(id, nil) } }
    }

    /// A workout started, the setting was turned off, or sign-out.
    func endAll() {
        guard activityId != nil || !Self.currentActivities().isEmpty else { return }
        activityId = nil
        date = nil
        Task { await Self.endEvery() }
    }

    // MARK: ActivityKit (nonisolated: the Activity stays local to each function)

    private nonisolated static func currentActivities() -> [(id: String, date: String)] {
        Activity<GTGDayAttributes>.activities.map { (id: $0.id, date: $0.attributes.date) }
    }

    private nonisolated static func update(_ id: String, _ content: ActivityContent<GTGDayAttributes.ContentState>) async {
        guard let activity = Activity<GTGDayAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(content)
    }

    private nonisolated static func end(_ id: String, _ content: ActivityContent<GTGDayAttributes.ContentState>?) async {
        guard let activity = Activity<GTGDayAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(content, dismissalPolicy: content == nil ? .immediate : .default)
    }

    private nonisolated static func endEvery() async {
        for activity in Activity<GTGDayAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
