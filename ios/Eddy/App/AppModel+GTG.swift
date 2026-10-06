import Foundation
import SwiftData
import UserNotifications

extension AppModel {
    /// Must run during launch (AppModel is created as @State in EddyApp), so actions tapped while the app was not
    /// running are delivered. The app's only notification-center delegate (notifications spec §10.2).
    func installNotificationDelegate() {
        let delegate = EddyNotificationDelegate(container: container, handlers: .init(
            afterLog: { [weak self] in await self?.syncAfterGTGLog() },
            snoozeGTG: { [weak self] programs, promptAt in await self?.gtg.snooze(programs, promptAt: promptAt) },
            startPlan: { [weak self] ids, isVariant in await self?.startPlanFromReminder(ids, isVariantGroup: isVariant) },
            skipPlans: { [weak self] ids in await self?.skipPlansFromReminder(ids) },
            reminderSnoozeMinutes: { [weak self] in await self?.notificationPrefs.reminderSnoozeMin ?? 15 },
            route: { [weak self] route in await self?.open(route) }))
        notificationDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
    }

    /// Spec §6: push the logged set now (the store already claimed this account's rows, so it syncs as this user).
    /// Then today's progress in pending prompts and the GTG day activity follow.
    func syncAfterGTGLog() async {
        await refresh(afterLocalChange: true)
        await notifications.gtg.reschedule()
        refreshGTGDayActivity()
    }

    /// BGAppRefresh (shared with M6's Health import): import/sync, then recompute every notification and look for
    /// new plans (spec §7.3, §10.3).
    func handleAppRefresh() async {
        if health.hasRequestedAuthorization {
            await health.backgroundRefresh()   // imports, syncs and schedules the next refresh
        } else {
            BackgroundRefresh.schedule()
            await refresh()
        }
        await notifications.rescheduleAll(reason: "background refresh")
    }

    /// True when a GTG program can prompt, so the app asks for background refresh even without Apple Health.
    var hasActiveGTGPrograms: Bool {
        ((try? context.fetchCount(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil }))) ?? 0) > 0
    }

    /// Spec §10.3: a `planned` plan from today to +3 days exists while reminders or plan-ready are on, so background
    /// refresh keeps reminders current and can announce new plans.
    var hasUpcomingPlansToWatch: Bool {
        let prefs = notificationPrefs
        guard prefs.schedulesReminders || prefs.sendsPlanReady else { return false }
        let today = TodayPlanner.localDateString(.now, timeZone: timeZone)
        let last = TodayPlanner.addDays(today, WorkoutReminderScheduler.lookaheadDays)
        let planned = PlannedWorkoutStatus.planned.rawValue
        let plans = (try? context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.status == planned }))) ?? []
        return plans.contains { $0.date >= today && $0.date <= last }
    }

    /// GTG "+N" from the GTG day Live Activity or Today: one set at the program's reps, no `prompt_at`.
    func logGTGSetNow(programId: UUID) async {
        guard let program = try? GTGProgram.find(id: programId, in: context), program.deletedAt == nil else { return }
        context.insert(GTGSet(programId: program.id, exerciseId: program.exerciseId, reps: program.repsPerSet,
                              status: .done, at: .now))
        try? context.save()
        await syncAfterGTGLog()
    }

    /// Pause until the next local midnight (GTG detail screen, spec §9.4); nil resumes.
    func setGTGPause(_ program: GTGProgram, until: Date?) {
        program.pausedUntil = until
        program.touch()
        try? context.save()
        requestSync()
        Task {
            await notifications.gtg.reschedule()
            refreshGTGDayActivity()
        }
    }

    /// The next local midnight in the settings time zone.
    func nextLocalMidnight(after now: Date = .now) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }

    /// Updates (or, with `canStart` from the foreground, starts) the GTG day Live Activity.
    func refreshGTGDayActivity(canStart: Bool = false) {
        guard !isUITesting, auth.userId != nil, let input = try? GTGScheduleInput.load(from: context) else { return }
        let allowed = input.prefs.showsGTGActivity && permissions.liveActivitiesEnabled && activeSession == nil
            && NotificationDeviceSettings.deliversOnThisDevice(defaults)
        gtgDayActivity.refresh(input: input, now: .now, canStart: canStart, allowed: allowed)
    }
}
