import Foundation
import SwiftData
import UserNotifications

struct GTGScheduleInput {
    let programs: [GTGProgramSnapshot]
    let timeZone: TimeZone
    /// Start of the newest unfinished app workout, if any.
    let activeWorkoutStartedAt: Date?
    /// The synced notification settings (defaults when no settings row exists yet).
    var prefs = NotificationPrefs()
    /// Timed `planned` plans (notifications §9.5); untimed plans never hold prompts.
    var holdPlans: [GTGHoldPlan] = []
    /// Exercise id → primary muscle ids, for the programs' and the plans' exercises.
    var primaryMuscles: [String: Set<String>] = [:]
    var muscleNames: [String: String] = [:]
    /// GTG sets of the last 36 hours, for today's progress.
    var recentSets: [GTGSetSnapshot] = []
    /// Local dates (YYYY-MM-DD) with a live rest plan that isn't skipped (rest-and-run spec §5).
    var restDates: Set<String> = []
    /// Spec §4 D: timed plans of yesterday and today in any state but skipped, so a hold that has ended (or whose
    /// session was started or done) still marks the prompts it held as never sent.
    var pastHoldPlans: [GTGHoldPlan] = []
    /// App workouts of the last 36 hours (an open one ends at the distant future): prompts inside them were never sent.
    var recentWorkouts: [DateInterval] = []
    /// Programs whose holds before sessions the athlete ignored today (`GTGHoldOverrides`): the start of the next local
    /// day. Holds starting before it no longer hold that program.
    var holdsIgnoredUntil: [UUID: Date] = [:]

    static func load(from context: ModelContext, now: Date = .now) throws -> GTGScheduleInput {
        let programs = try context.fetch(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.createdAt)]))
        let settings = try context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.deletedAt == nil })).first
        let timeZone = settings.flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        var open = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt == nil && $0.deletedAt == nil && $0.source == "app" },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        open.fetchLimit = 1
        let workoutStartedAt = try context.fetch(open).first?.startedAt

        let planned = PlannedWorkoutStatus.planned.rawValue
        let plans = try context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.status == planned && $0.startTime != nil }))
        // A variant group whose session was started or done holds nothing through its other variants.
        let started = PlannedWorkoutStatus.started.rawValue
        let done = PlannedWorkoutStatus.done.rawValue
        let settledRows = try context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.variantGroup != nil && ($0.status == started || $0.status == done) }))
        let settled = PlanVariantGroups.settledKeys(settledRows.map { ($0.date, $0.variantGroup, $0.statusValue) })
        let holdPlans = plans
            .filter { !settled.contains(PlanVariantGroups.key(date: $0.date, group: $0.variantGroup) ?? "") }
            .compactMap(\.holdPlan)

        let firstPlanDate = TodayPlanner.addDays(DayKey.string(now, timeZone: timeZone), -1)
        let skippedPlan = PlannedWorkoutStatus.skipped.rawValue
        let pastPlans = try context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
            $0.deletedAt == nil && $0.status != skippedPlan && $0.startTime != nil && $0.date >= firstPlanDate
        })).compactMap(\.holdPlan)
        let ids = Array(Set(programs.map(\.exerciseId) + holdPlans.flatMap(\.mainExerciseIds) + pastPlans.flatMap(\.mainExerciseIds)))
        let exercises = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { ids.contains($0.id) }))
        let names = Dictionary(exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let primary = Dictionary(exercises.map { ($0.id, Set($0.primaryMuscleIds)) }, uniquingKeysWith: { first, _ in first })
        let muscleNames = Dictionary(try context.fetch(FetchDescriptor<Muscle>()).map { ($0.id, $0.name.lowercased()) },
                                     uniquingKeysWith: { first, _ in first })
        let today = DayKey.string(now, timeZone: timeZone)
        let since = now.addingTimeInterval(-36 * 3600)
        let sets = try context.fetch(FetchDescriptor<GTGSet>(predicate: #Predicate { $0.at >= since && $0.deletedAt == nil }))
        let workouts = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.startedAt >= since && $0.deletedAt == nil && $0.source == "app" }))
            .map { DateInterval(start: $0.startedAt, end: max($0.startedAt, $0.endedAt ?? .distantFuture)) }
        let rest = PlanKind.rest.rawValue
        let skipped = PlannedWorkoutStatus.skipped.rawValue
        let firstRestDate = TodayPlanner.addDays(DayKey.string(now, timeZone: timeZone), -1)
        let restDates = try context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
            $0.deletedAt == nil && $0.kind == rest && $0.status != skipped && $0.date >= firstRestDate
        })).map(\.date)
        return GTGScheduleInput(
            programs: programs.map {
                $0.snapshot(exerciseName: names[$0.exerciseId] ?? $0.exerciseId,
                            dayOverride: GTGDayOverrides.mode($0.id, day: today), day: today)
            },
            timeZone: timeZone,
            activeWorkoutStartedAt: workoutStartedAt,
            prefs: settings?.notificationPrefs ?? NotificationPrefs(),
            holdPlans: holdPlans,
            primaryMuscles: primary,
            muscleNames: muscleNames,
            recentSets: sets.map(\.snapshot),
            restDates: Set(restDates),
            pastHoldPlans: pastPlans,
            recentWorkouts: workouts,
            holdsIgnoredUntil: GTGHoldOverrides.ignoredUntil(programIds: programs.map(\.id), now: now, timeZone: timeZone))
    }

    /// Holds before timed sessions (empty when `pause_before_sessions` is off).
    func holds(now: Date) -> [GTGHold] {
        guard prefs.gtgPauseBeforeSessions else { return [] }
        return GTGHoldPlanner.holds(plans: holdPlans, programs: programs, primaryMuscles: primaryMuscles,
                                    settings: GTGHoldPlanner.Settings(prefs), now: now, timeZone: timeZone)
            .filter { hold in holdsIgnoredUntil[hold.programId].map { hold.interval.start >= $0 } ?? true }
    }

    /// The part of `interval` before `now`, or nil when it starts later.
    private static func beforeNow(_ interval: DateInterval, _ now: Date) -> DateInterval? {
        guard interval.start < now else { return nil }
        return DateInterval(start: interval.start, end: min(interval.end, now))
    }

    /// GTG pauses for the whole of local `date`: it is a rest day and `gtg.pause_on_rest_days` is on.
    func pausesForRest(on date: String) -> Bool {
        prefs.gtgPauseOnRestDays && restDates.contains(date)
    }

    /// Every window in which a program's prompts are dropped: the holds before sessions (`holds`) and, with
    /// `pause_on_rest_days`, each rest day from midnight to midnight for every program. Prompts, snoozes, the countdowns
    /// and the GTG day activity all read these, so they agree.
    func heldWindows(now: Date) -> [UUID: [DateInterval]] {
        var windows = GTGHoldPlanner.windows(holds(now: now))
        // Spec §4 D: what held today's prompts before now, even if it no longer does (a hold that ended, a session
        // started or done, a workout that finished). Only the part before now: ahead, the current holds decide.
        let past = recentWorkouts.compactMap { Self.beforeNow($0, now) }
        if prefs.gtgPauseBeforeSessions {
            let ended = GTGHoldPlanner.holds(plans: pastHoldPlans, programs: programs, primaryMuscles: primaryMuscles,
                                             settings: GTGHoldPlanner.Settings(prefs), now: now, timeZone: timeZone,
                                             includeEnded: true)
            for (programId, list) in GTGHoldPlanner.windows(ended) {
                windows[programId] = (windows[programId] ?? []) + list.compactMap { Self.beforeNow($0, now) }
            }
        }
        if !past.isEmpty {
            for program in programs { windows[program.id] = (windows[program.id] ?? []) + past }
        }
        guard prefs.gtgPauseOnRestDays, !restDates.isEmpty else { return windows }
        let days = restDates.sorted().compactMap { date -> DateInterval? in
            guard let start = PlanTime.localDay(date, timeZone: timeZone),
                  let end = PlanTime.localDay(TodayPlanner.addDays(date, 1), timeZone: timeZone), end > start else { return nil }
            return DateInterval(start: start, end: end)
        }
        guard !days.isEmpty else { return windows }
        for program in programs {
            windows[program.id] = ((windows[program.id] ?? []) + days).sorted { $0.start < $1.start }
        }
        return windows
    }
}

/// The GTG part of the notification schedule (M8, extended by the notifications spec §9): prompts with progress, holds
/// before planned sessions, manual pauses, the opt-in hold notes, and snoozes.
@MainActor
final class GTGNotificationService {
    private let container: ModelContainer
    private let center: any NotificationCenterClient
    private let defaults: UserDefaults
    /// Asks for permission through the explanation screen; nil in tests that only schedule.
    weak var permissions: NotificationPermissionService?
    /// Every schedule change runs here, one at a time; `NotificationCoordinator` queues its reschedules on it too.
    let queue = SerialJobQueue()

    init(container: ModelContainer, center: any NotificationCenterClient = SystemNotificationCenterClient(),
         defaults: UserDefaults = .standard) {
        self.container = container
        self.center = center
        self.defaults = defaults
    }

    static func isGTG(_ identifier: String) -> Bool {
        NotificationIdentifiers.isGTG(identifier)
    }

    /// Scheduled GTG requests a reschedule replaces (snoozes and retries stay until they fire).
    static func isReplacedOnReschedule(_ identifier: String) -> Bool {
        identifier.hasPrefix(NotificationIdentifiers.gtgPrompt) || identifier.hasPrefix(NotificationIdentifiers.gtgHold)
    }

    /// Registers the GTG categories (one per rep count, so "Done · 5 reps"), keeping categories registered elsewhere.
    /// The app's reschedules go through `NotificationCoordinator`, which writes every category at once instead.
    func registerCategory(repCounts: Set<Int> = [], snoozeMin: Int = NotificationPrefs.defaults.gtgSnoozeMin) async {
        var categories = await center.categories()
        categories = categories.filter { !NotificationIdentifiers.isGTGCategory($0.identifier) }
        categories.formUnion(GTGNotificationContent.categories(repCounts: repCounts, snoozeMin: snoozeMin))
        center.setCategories(categories)
    }

    /// Replaces all pending GTG prompts and hold notes with the next `horizon_h` hours of prompts, from the adaptive
    /// schedule (§9.8: today's logged sets move them), and clears prompts a later set made stale. Requests other
    /// schedulers keep pending (rest over, a hold's alerts, reminders, snoozes) are counted first, so the total stays
    /// under iOS's 64 pending requests (`NotificationBudget`).
    /// `requestPermissionIfNeeded` is for foreground triggers only (app open): a program created by Claude over MCP
    /// arrives by sync without the editor ever asking, so the explanation screen appears then.
    /// The app reschedules through `NotificationCoordinator.rescheduleAll`, which runs reminders and then this.
    func reschedule(now: Date = .now, requestPermissionIfNeeded: Bool = false) async {
        await queue.run {
            await self.performReschedule(now: now, requestPermissionIfNeeded: requestPermissionIfNeeded, registersCategories: true)
        }
    }

    /// Runs inside a `queue` job. `registersCategories` false: the caller writes the GTG categories itself.
    func performReschedule(now: Date, requestPermissionIfNeeded: Bool, registersCategories: Bool) async {
        guard let input = try? GTGScheduleInput.load(from: container.mainContext, now: now) else { return }
        let status = await center.authorizationStatus()
        if status == .notDetermined, requestPermissionIfNeeded, !input.programs.isEmpty, input.prefs.schedulesGTG {
            await permissions?.requestIfUndetermined(reason: .gtgProgram)
        }
        var pending = await center.pendingRequests()
        // §9.8: every logged set restarts the adaptive schedule, so an earlier prompt still on the lock screen, or a
        // snooze of one, is stale once a set (from any device) was logged after it. Answering it would log twice.
        let staleSnoozes = GTGSchedule.staleIdentifiers(
            pending.filter { $0.identifier.hasPrefix(NotificationIdentifiers.gtgSnooze) }, sets: input.recentSets)
        if !staleSnoozes.isEmpty {
            center.removePending(staleSnoozes)
            pending.removeAll { staleSnoozes.contains($0.identifier) }
        }
        let staleDelivered = GTGSchedule.staleIdentifiers(await center.deliveredRequests(), sets: input.recentSets)
        if !staleDelivered.isEmpty { center.removeDelivered(staleDelivered) }
        let ours = pending.map(\.identifier).filter(Self.isReplacedOnReschedule)
        guard status == .authorized || status == .provisional,
              input.prefs.schedulesGTG, NotificationDeviceSettings.deliversOnThisDevice(defaults) else {
            center.removePending(ours)
            return
        }

        let holds = input.holds(now: now)
        let windows = input.heldWindows(now: now)
        let budget = NotificationBudget.allocate(pendingOutsideScheduler: pending.count - ours.count, wantedReminders: 0,
                                                 wantedHoldNotes: input.prefs.gtgNotifyPauses ? NotificationBudget.maxHoldNotes : 0)
        let notes = input.prefs.gtgNotifyPauses
            ? GTGHoldPlanner.noteRequests(holds, muscleNames: input.muscleNames, now: now, timeZone: input.timeZone,
                                          limit: budget.holdNotes)
            : []
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: input.activeWorkoutStartedAt,
                                                           now: now, timeZone: input.timeZone)
        // Only the due-or-next prompt per program and day (spec §4 D): no new countdown while a prompt is unanswered.
        let prompts = NotificationScheduler.deliverable(for: input.programs, from: now, timeZone: input.timeZone,
                                                    horizon: Double(input.prefs.gtgHorizonH) * 3600,
                                                    limit: max(0, budget.gtgPrompts), suppressUntil: suppress, holds: windows,
                                                    sets: input.recentSets)
        let byID = Dictionary(uniqueKeysWithValues: input.programs.map { ($0.id, $0) })
        let progress = input.prefs.gtgShowProgress ? todaysProgress(input, now: now) : [:]
        let today = DayKey.string(now, timeZone: input.timeZone)

        if registersCategories {
            await registerCategory(repCounts: Set(input.programs.map(\.repsPerSet)), snoozeMin: input.prefs.gtgSnoozeMin)
        }
        let wanted = notes + prompts.compactMap { prompt in
            let sameDay = DayKey.string(prompt.fireDate, timeZone: input.timeZone) == today
            return GTGNotificationContent.request(for: prompt, programs: byID, now: now, progress: sameDay ? progress : [:])
        }
        // Only what changed: a log moves today's prompts and their progress line, not the days after it. Stale ones
        // go first, so the total never passes the budget.
        let diff = PendingRequestDiff.plan(pending: pending.filter { Self.isReplacedOnReschedule($0.identifier) }, wanted: wanted)
        center.removePending(diff.remove)
        await PendingRequestDiff.addAll(diff.add, to: center)
        lastRescheduleChanges = diff.remove.count + diff.add.count
    }

    /// Requests the last reschedule removed or added (tests check an unchanged schedule touches none).
    private(set) var lastRescheduleChanges = 0

    private func todaysProgress(_ input: GTGScheduleInput, now: Date) -> [UUID: GTGDaySummary] {
        Dictionary(uniqueKeysWithValues: input.programs.map {
            ($0.id, GTGStats.today(input.recentSets, programId: $0.id, now: now, timeZone: input.timeZone))
        })
    }

    /// Notifications §9.2: the Snooze action. One snooze is pending at a time; a new one replaces it. Nothing is
    /// scheduled (and a pending snooze stays) when a regular prompt comes soon anyway, or the snooze would land in a
    /// hold, a pause or after the window.
    func snooze(_ items: [GTGPromptProgram], promptAt: Date?, now: Date = .now) async {
        await queue.run { await self.performSnooze(items, promptAt: promptAt, now: now) }
    }

    private func performSnooze(_ items: [GTGPromptProgram], promptAt: Date?, now: Date) async {
        guard let input = try? GTGScheduleInput.load(from: container.mainContext, now: now),
              input.prefs.schedulesGTG else { return }
        let ids = Set(items.map(\.programId))
        let programs = input.programs.filter { ids.contains($0.id) }
        let windows = input.heldWindows(now: now)
        guard let fire = NotificationScheduler.snoozeFireDate(for: programs, now: now, snoozeMin: input.prefs.gtgSnoozeMin,
                                                              timeZone: input.timeZone, holds: windows, sets: input.recentSets),
              let request = GTGNotificationContent.snoozeRequest(programs: items, promptAt: promptAt, fireDate: fire, now: now)
        else { return }   // no new snooze: a pending one stays
        let previous = await center.pendingRequests().map(\.identifier).filter { $0.hasPrefix(NotificationIdentifiers.gtgSnooze) }
        center.removePending(previous)
        await center.add(request)
    }

    /// Sign-out: no GTG prompt (pending or still on the lock screen) may log for the next account.
    func removeAll() async {
        await queue.run { await self.performRemoveAll() }
    }

    private func performRemoveAll() async {
        let pending = await center.pendingRequests().map(\.identifier).filter(Self.isGTG)
        center.removePending(pending)
        let delivered = await center.deliveredIdentifiers().filter(Self.isGTG)
        center.removeDelivered(delivered)
    }

    /// Debug helper for simulator verification: the same content, delivered in 5 s.
    func sendTestPrompt(for program: GTGProgramSnapshot) async {
        let item = GTGPromptProgram(programId: program.id, exerciseId: program.exerciseId,
                                    exerciseName: program.exerciseName, reps: program.repsPerSet)
        guard let content = GTGNotificationContent.content(for: [item]) else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        await center.add(UNNotificationRequest(identifier: GTGNotificationContent.testIdentifierPrefix + UUID().uuidString,
                                               content: content, trigger: trigger))
    }
}
