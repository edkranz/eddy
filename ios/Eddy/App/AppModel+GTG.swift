import Foundation
import SwiftData
import UserNotifications

extension AppModel {
    /// Must run during launch (AppModel is created as @State in EddyApp), so actions tapped while the app was not
    /// running are delivered. The app's only notification-center delegate (notifications spec §10.2).
    func installNotificationDelegate() {
        let delegate = EddyNotificationDelegate(container: container, handlers: .init(
            afterLog: { [weak self] in await self?.syncAfterGTGLog() },
            // A Done or Other reps answer while Eddy is open: the same sound and haptic as the Today card.
            loggedReps: { await Feedback.gtgLogged() },
            snoozeGTG: { [weak self] programs, promptAt in await self?.gtg.snooze(programs, promptAt: promptAt) },
            startPlan: { [weak self] ids, isVariant in await self?.startPlanFromReminder(ids, isVariantGroup: isVariant) },
            skipPlans: { [weak self] ids in await self?.skipPlansFromReminder(ids) },
            reminderSnoozeMinutes: { [weak self] in
                await self?.notificationPrefs.reminderSnoozeMin ?? NotificationPrefs.defaults.reminderSnoozeMin
            },
            route: { [weak self] route in await self?.open(route) }))
        notificationDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
    }

    /// Spec §6: push the logged set now (the store already claimed this account's rows, so it syncs as this user).
    /// Today's progress in pending prompts and the GTG day activity follow first: they are local, so a notification
    /// action or the Live Activity's "+N" returns to iOS without waiting on the network. The push runs after, under a
    /// background-task assertion (`pushInBackground`).
    func syncAfterGTGLog() async {
        await notifications.rescheduleAll(reason: "gtg log")   // refreshes the GTG day activity too
        pushInBackground(reason: "gtg-log")
    }

    /// BGAppRefresh (shared with M6's Health import): import/sync, then recompute every notification and look for
    /// new plans (spec §7.3, §10.3). Background-scoped (`RefreshScope`): one sync, no photo upload, reference delta or
    /// recovery fetch. When iOS ends the task early, the sync in flight is cancelled (its rows stay queued) and the
    /// reschedule, which is local, still runs. The next refresh is asked for only while something needs it.
    func handleAppRefresh() async {
        await Perf.interval("bgRefresh") { await performAppRefresh() }
    }

    private func performAppRefresh() async {
        await withTaskCancellationHandler {
            if health.hasRequestedAuthorization {
                await health.importAndSync()   // imports, pushing what changed
            }
            await refresh()   // the pull (stands down if the import's push just ran one)
        } onCancel: {
            Task { @MainActor in self.cancelNetworkWork() }
        }
        await notifications.rescheduleAll(reason: "background refresh")
        if needsBackgroundRefresh { BackgroundRefresh.schedule() }
    }

    /// Whether to ask iOS for BGAppRefresh: signed in, and Apple Health is connected, a GTG program can prompt, or
    /// reminders or plan-ready notes are on. Signed out, or with none of them, the app is not woken at all.
    var needsBackgroundRefresh: Bool {
        guard auth.userId != nil else { return false }
        return health.hasRequestedAuthorization || hasActiveGTGPrograms || watchesForPlans
    }

    /// True when a GTG program can prompt, so the app asks for background refresh even without Apple Health.
    var hasActiveGTGPrograms: Bool {
        ((try? context.fetchCount(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil }))) ?? 0) > 0
    }

    /// Spec §10.3: while workout reminders or plan-ready notes are on, background refresh keeps running even with no
    /// plan on the device yet, so a plan Claude writes overnight is pulled, announced and reminded without the user
    /// opening the app.
    var watchesForPlans: Bool {
        guard auth.userId != nil else { return false }
        let prefs = notificationPrefs
        return prefs.schedulesReminders || prefs.sendsPlanReady
    }

    /// GTG "+N" from the GTG day Live Activity's tick or the Today card: one set at the program's reps, no `prompt_at`
    /// (spec §9.3: these are never deduplicated). The activity shows the new count at once, before the sync.
    /// `playFeedback`: the Live Activity path plays the sound and haptic itself (only while the app is in front);
    /// the Today card uses `.sensoryFeedback` and plays its own sound.
    /// `reps`: a custom count from the tick's hold menu; nil logs the program's reps per set.
    func logGTGSetNow(programId: UUID, reps: Int? = nil, playFeedback: Bool = false) async {
        guard let program = try? GTGProgram.find(id: programId, in: context), program.deletedAt == nil else { return }
        let count = min(max(reps ?? program.repsPerSet, 0), GTGActionParser.maxReps)
        context.insert(GTGSet(programId: program.id, exerciseId: program.exerciseId, reps: count,
                              status: .done, at: .now))
        try? context.save()
        Breadcrumbs.add(.action, "GTG set logged: \(program.exerciseId)")
        if playFeedback { Feedback.gtgLogged() }
        // From Today (in front) the tick may also start the day's activity if it is not running yet.
        refreshGTGDayActivity(canStart: Feedback.appIsActive)
        await syncAfterGTGLog()
    }

    /// The tick's hold menu: take back the program's most recent set logged today (a tombstone that syncs). Returns
    /// whether a set was removed.
    @discardableResult
    func removeLastGTGSet(programId: UUID, now: Date = .now) async -> Bool {
        let start = Calendar.current.startOfDay(for: now)
        var descriptor = FetchDescriptor<GTGSet>(
            predicate: #Predicate { $0.programId == programId && $0.deletedAt == nil && $0.at >= start },
            sortBy: [SortDescriptor(\GTGSet.at, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let last = try? context.fetch(descriptor).first else { return false }
        last.markDeleted()
        try? context.save()
        Breadcrumbs.add(.action, "GTG set removed: \(last.exerciseId)")
        refreshGTGDayActivity()
        await syncAfterGTGLog()
        return true
    }

    /// Pause until the next local midnight (GTG detail screen, spec §9.4); nil resumes.
    func setGTGPause(_ program: GTGProgram, until: Date?) {
        program.pausedUntil = until
        program.touch()
        try? context.save()
        requestSync()
        Task { await notifications.rescheduleAll(reason: "gtg pause") }
    }

    /// "Ignore hold today" (issue #63): prompts for the program go through the holds before planned sessions until
    /// local midnight.
    func ignoreGTGHoldToday(_ program: GTGProgram) {
        GTGHoldOverrides.ignore(program.id, day: DayKey.string(.now, timeZone: timeZone))
        Breadcrumbs.add(.action, "GTG hold ignored: \(program.exerciseId)")
        invalidateGTGScheduleInput()
        refreshGTGDayActivity()
        Task { await notifications.rescheduleAll(reason: "gtg hold ignored") }
    }

    /// "Start for today" / "End for today" (issue #77): run the program today although its weekdays skip it, or stop
    /// it for today; nil goes back to the schedule. Prompts, countdowns and the day activity follow at once.
    func setGTGDayOverride(_ program: GTGProgram, _ mode: GTGDayOverrides.Mode?) {
        GTGDayOverrides.set(mode, for: program.id, day: DayKey.string(.now, timeZone: timeZone))
        Breadcrumbs.add(.action, "GTG day override \(mode?.rawValue ?? "cleared"): \(program.exerciseId)")
        invalidateGTGScheduleInput()
        refreshGTGDayActivity(canStart: mode == .start && Feedback.appIsActive)
        Task { await notifications.rescheduleAll(reason: "gtg day override") }
    }

    /// The next local midnight in the settings time zone.
    func nextLocalMidnight(after now: Date = .now) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }

    /// The GTG schedule's input as the notifications see it, so the countdowns show the prompt that will really fire.
    /// Loaded (8 fetches) once and reused by the Today card's redraws and the GTG day activity until a save touches the
    /// rows it reads (`gtgInputEntities`), the local day changes, or 10 minutes pass.
    func gtgScheduleInput(now: Date = .now) -> GTGScheduleInput? {
        if let cache = gtgInputCache, abs(now.timeIntervalSince(cache.loadedAt)) < 600,
           DayKey.string(now, timeZone: cache.input.timeZone) == cache.day {
            return cache.input
        }
        gtgInputLoads += 1
        guard let input = try? GTGScheduleInput.load(from: context, now: now) else {
            gtgInputCache = nil
            return nil
        }
        gtgInputCache = GTGInputCache(input: input, loadedAt: now, day: DayKey.string(now, timeZone: input.timeZone))
        return input
    }

    /// The rows `GTGScheduleInput.load` reads.
    nonisolated static let gtgInputEntities: Set<String> = [
        "GTGProgram", "GTGSet", "PlannedWorkout", "UserSettings", "Workout", "Exercise", "Muscle",
    ]

    func invalidateGTGScheduleInput() {
        gtgInputCache = nil
    }

    /// Updates (or, with `canStart` from the foreground, starts) the GTG day Live Activity.
    func refreshGTGDayActivity(canStart: Bool = false) {
        guard !isUITesting, auth.userId != nil, let input = gtgScheduleInput() else { return }
        let allowed = input.prefs.showsGTGActivity && permissions.liveActivitiesEnabled && activeSession == nil
            && NotificationDeviceSettings.deliversOnThisDevice(defaults)
        gtgDayActivity.refresh(input: input, now: .now, canStart: canStart, allowed: allowed)
    }
}

/// A loaded `GTGScheduleInput` and what it was loaded for.
struct GTGInputCache {
    let input: GTGScheduleInput
    let loadedAt: Date
    let day: String
}
