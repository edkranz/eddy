import Foundation
import SwiftData
import UserNotifications

/// One entry point for every scheduled notification (notifications spec §7). `rescheduleAll` runs one recompute at
/// a time, on the same queue as GTG's snoozes, and each scheduler replaces only its own identifier prefix: workout
/// reminders first, then GTG (prompts and hold notes), which gets what is left of the 64-request budget. Both
/// schedulers' categories are written in one call. Everything is computed on the device from synced data; the server
/// schedules nothing.
@MainActor
final class NotificationCoordinator {
    private let container: ModelContainer
    private let center: any NotificationCenterClient
    private let defaults: UserDefaults
    let gtg: GTGNotificationService
    private let permissions: NotificationPermissionService
    /// True while the app is in the foreground ("plan ready" then stays silent: Today already shows the plan).
    var isAppActive: @MainActor () -> Bool = { false }
    /// Called after each reschedule, so the GTG day Live Activity can follow (holds, next prompt). True when a caller
    /// asked for the activity to start if it is not running (`startsGTGActivity`).
    var onRescheduled: (@MainActor (_ startsGTGActivity: Bool) -> Void)?
    /// The request waiting for the next recompute. It reads the data when it starts, so a request made meanwhile
    /// merges into it instead of queueing one more full recompute.
    private var pending: PendingReschedule?
    /// Drains `pending` until none is left: one recompute at a time, a request made during one gets one trailing run.
    private var drain: Task<Void, Never>?
    /// Full recomputes run (tests check that a burst of requests coalesces).
    private(set) var reschedulesRun = 0
    /// When the last recompute finished.
    private(set) var lastRescheduledAt: Date?

    /// A value type on purpose. Build 14 (Xcode 27, Swift 6.4, -O) kept this state in a small class whose first stored
    /// property was a `Date`, so its field offsets were set at runtime; the optimizer read two of them before the
    /// class's metadata was initialised, and the first instance was written over its own isa: the app crashed when it
    /// was freed, ~1 s after every signed-in launch. A struct's offsets come from its metadata and can't be read early.
    private struct PendingReschedule {
        var now: Date
        var requestPermission: Bool
        var startsGTGActivity: Bool
    }
    /// App activation reschedules only when the last recompute is older than this (`skipIfRanWithin`).
    static let activationWindow: TimeInterval = 60
    /// True while signing out: reschedules do nothing, so none can add the old account's notifications back between
    /// `removeAll` and the wipe of its data.
    var holdsReschedules = false

    init(container: ModelContainer, center: any NotificationCenterClient, defaults: UserDefaults,
         gtg: GTGNotificationService, permissions: NotificationPermissionService) {
        self.container = container
        self.center = center
        self.defaults = defaults
        self.gtg = gtg
        self.permissions = permissions
    }

    private var context: ModelContext { container.mainContext }

    /// The settings row's prefs and time zone (defaults when no row has synced yet).
    private func settings() -> (prefs: NotificationPrefs, timeZone: TimeZone) {
        let row = try? context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.deletedAt == nil })).first
        return (row?.notificationPrefs ?? NotificationPrefs(), row.flatMap { TimeZone(identifier: $0.timezone) } ?? .current)
    }

    /// Later than any plan's date (local dates compare as strings).
    private static let lastDate = "9999-12-31"

    /// Live plans dated `from`...`to` (local dates compare as strings).
    private func liveRows(from: String, to: String) -> [PlannedWorkout] {
        (try? context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.date >= from && $0.date <= to }))) ?? []
    }

    private func reminderPlans(from: String, to: String) -> [ReminderPlan] {
        let plans = liveRows(from: from, to: to)
        let profiles = (try? context.fetch(FetchDescriptor<EquipmentProfile>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        let names = Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let units = (try? context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.deletedAt == nil })).first)?
            .unitSystem ?? .metric
        return plans.sorted { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }
            .map { $0.reminderPlan(profileName: $0.equipmentProfileId.flatMap { names[$0] }, units: units) }
    }

    /// Recomputes every category: the app's only way to reschedule (GTG logs, pauses and program edits too, so the
    /// two schedulers never run side by side). `requestPermissionIfNeeded` only for foreground triggers (app open): it
    /// may show the explanation screen when a GTG program or a reminder exists and permission is undecided.
    /// `startsGTGActivity`: the GTG day activity may start (foreground triggers: sign-in, activation, a workout ended).
    /// Requests made while one waits in the queue join it (one recompute, the flags combined, the latest `now`); one
    /// made while a recompute runs queues a single trailing run, so the newest data always wins.
    /// `skipIfRanWithin`: a recompute that finished this recently stands (the launch's sign-in and activation triggers).
    func rescheduleAll(reason: String = "", now: Date = .now, requestPermissionIfNeeded: Bool = false,
                       startsGTGActivity: Bool = false, skipIfRanWithin: TimeInterval? = nil) async {
        if let window = skipIfRanWithin, let last = lastRescheduledAt, pending == nil, drain == nil,
           Date.now.timeIntervalSince(last) < window {
            onRescheduled?(startsGTGActivity)
            return
        }
        if var waiting = pending {
            waiting.now = max(waiting.now, now)
            waiting.requestPermission = waiting.requestPermission || requestPermissionIfNeeded
            waiting.startsGTGActivity = waiting.startsGTGActivity || startsGTGActivity
            pending = waiting
        } else {
            pending = PendingReschedule(now: now, requestPermission: requestPermissionIfNeeded,
                                        startsGTGActivity: startsGTGActivity)
        }
        if drain == nil {
            drain = Task { @MainActor [weak self] in await self?.drainPending() }
        }
        await drain?.value
    }

    private func drainPending() async {
        while let job = pending {
            pending = nil
            await gtg.queue.run { [weak self] in
                guard let self, !self.holdsReschedules else { return }
                self.reschedulesRun += 1
                await Perf.interval("reschedule") {
                    await self.registerCategories()
                    await self.performReminders(now: job.now, requestPermissionIfNeeded: job.requestPermission)
                    await self.performMaxTestReminder(now: job.now)
                    await self.gtg.performReschedule(now: job.now, requestPermissionIfNeeded: job.requestPermission,
                                                     registersCategories: false)
                }
                self.lastRescheduledAt = .now
            }
            onRescheduled?(job.startsGTGActivity)
        }
        drain = nil
    }

    /// The reminder and GTG categories in one write (keeping any registered elsewhere): written separately, each
    /// scheduler's read of the other's could miss a write iOS had not applied yet, and drop it. Not written when
    /// unchanged (most reschedules): each write is an XPC call that iOS persists.
    private func registerCategories() async {
        let prefs = settings().prefs
        let programs = (try? context.fetch(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil }))) ?? []
        let current = await center.categories()
        var categories = current.filter {
            !NotificationIdentifiers.isPlanReminderCategory($0.identifier) && !NotificationIdentifiers.isGTGCategory($0.identifier)
        }
        categories.formUnion(WorkoutReminderScheduler.categories(snoozeMin: prefs.reminderSnoozeMin))
        categories.formUnion(GTGNotificationContent.categories(repCounts: Set(programs.map(\.repsPerSet)),
                                                               snoozeMin: prefs.gtgSnoozeMin))
        guard categories != current else { return }
        center.setCategories(categories)
    }

    private func performReminders(now: Date, requestPermissionIfNeeded: Bool) async {
        let (prefs, timeZone) = settings()
        let today = DayKey.string(now, timeZone: timeZone)
        let wanted = WorkoutReminderScheduler.requests(
            plans: reminderPlans(from: today, to: TodayPlanner.addDays(today, WorkoutReminderScheduler.lookaheadDays)),
            now: now, timeZone: timeZone)
        let status = await center.authorizationStatus()
        if status == .notDetermined, requestPermissionIfNeeded, !wanted.isEmpty, prefs.schedulesReminders {
            await permissions.requestIfUndetermined(reason: .reminder)
        }

        let pendingRequests = await center.pendingRequests()
        // A reminder's "In N min" copy goes too once its plan is started, done, skipped or deleted.
        let staleSnoozes = Self.staleReminderSnoozes(
            pendingRequests.map { ($0.identifier, WorkoutReminderScheduler.planIds(from: $0.content.userInfo)) },
            planned: plannedIds(Set(pendingRequests.flatMap { WorkoutReminderScheduler.planIds(from: $0.content.userInfo) })))
        center.removePending(staleSnoozes)
        let pending = pendingRequests.map(\.identifier).filter { !staleSnoozes.contains($0) }
        let ours = pending.filter(Self.isScheduledReminder)
        guard status == .authorized || status == .provisional, prefs.schedulesReminders,
              NotificationDeviceSettings.deliversOnThisDevice(defaults) else {
            center.removePending(ours)
            return
        }
        // GTG prompts and hold notes are replaced right after this, so they do not count against the reminders.
        let outside = pending.filter { !Self.isScheduledReminder($0) && !GTGNotificationService.isReplacedOnReschedule($0) }
        let budget = NotificationBudget.allocate(pendingOutsideScheduler: outside.count, wantedReminders: wanted.count,
                                                 wantedHoldNotes: 0)
        let chosen = Array(wanted.prefix(budget.reminders))
            .map { WorkoutReminderScheduler.notificationRequest(for: $0, timeZone: timeZone) }
        let diff = PendingRequestDiff.plan(pending: pendingRequests.filter { ours.contains($0.identifier) }, wanted: chosen)
        center.removePending(diff.remove)
        center.removePending(Self.gtgRoomForReminders(pending: pendingRequests.filter { pending.contains($0.identifier) },
                                                      removing: diff.remove, adding: diff.add))
        await PendingRequestDiff.addAll(diff.add, to: center)
    }

    /// The Saturday 09:00 "max test due" reminder (#16 - Max test reminders): lifts the athlete opted into and GTG
    /// programs that are due, unless a plan on that weekend covers them. It keeps its own identifier, so the other
    /// schedulers count it as pending from elsewhere and size themselves around it.
    private func performMaxTestReminder(now: Date) async {
        let (prefs, timeZone) = settings()
        let pendingRequests = await center.pendingRequests()
        let ours = pendingRequests.filter { $0.identifier == NotificationIdentifiers.maxTestWeekend }
        let status = await center.authorizationStatus()
        var wanted: [UNNotificationRequest] = []
        if (status == .authorized || status == .provisional), prefs.sendsMaxTestReminder,
           NotificationDeviceSettings.deliversOnThisDevice(defaults) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            // Due is judged as of the reminder's own time: a lift that falls due between now and Saturday 09:00 counts.
            // Only tests completed by now are tests.
            let fire = NotificationScheduler.weekendMaxTestFireDate(after: now, calendar: calendar) ?? now
            let lifts = LiftMaxTests.due(in: context, now: fire, timeZone: timeZone, testsUntil: now)
            let programs = (try? context.fetch(FetchDescriptor<GTGProgram>(
                predicate: #Predicate { $0.active == true && $0.deletedAt == nil }))) ?? []
            let gtg = programs.filter { $0.maxTestDue(now: fire) }.map(\.exerciseId)
            if !lifts.isEmpty || !gtg.isEmpty {
                let today = DayKey.string(now, timeZone: timeZone)
                let plans = reminderPlans(from: today, to: TodayPlanner.addDays(today, NotificationScheduler.weekendLookaheadDays))
                wanted = NotificationScheduler.weekendMaxTestRequest(
                    dueLifts: lifts, dueGTG: gtg, plans: plans, now: now, calendar: calendar,
                    names: Exercise.names(for: lifts + gtg, in: context)).map { [$0] } ?? []
            }
        }
        let diff = PendingRequestDiff.plan(pending: ours, wanted: wanted)
        center.removePending(diff.remove)
        center.removePending(Self.gtgRoomForReminders(pending: pendingRequests, removing: diff.remove, adding: diff.add))
        await PendingRequestDiff.addAll(diff.add, to: center)
    }

    /// GTG's prompts and hold notes are not counted against the reminders (the GTG step after them replaces them
    /// against what is left), but until it runs they are still pending. A GTG-only reschedule that ran first sized
    /// them without these reminders, so adding the reminders could pass the budget (63 of 60 in the Release run of
    /// `overlappingReschedulesStayWithinTheBudget`). The ids of the latest-firing ones that make room; the GTG step
    /// refills to its budget.
    static func gtgRoomForReminders(pending: [UNNotificationRequest], removing: [String],
                                    adding: [UNNotificationRequest]) -> [String] {
        let removed = Set(removing)
        let left = pending.filter { !removed.contains($0.identifier) }
        let leftIds = Set(left.map(\.identifier))
        let excess = left.count + adding.filter { !leftIds.contains($0.identifier) }.count - NotificationBudget.maxPendingTotal
        guard excess > 0 else { return [] }
        let gtg = left.filter { GTGNotificationService.isReplacedOnReschedule($0.identifier) }
        return gtg.sorted { (PendingRequestDiff.fireDate($0) ?? .distantFuture) > (PendingRequestDiff.fireDate($1) ?? .distantFuture) }
            .prefix(excess).map(\.identifier)
    }

    /// The ids among `ids` of live plans that are still `planned`.
    private func plannedIds(_ ids: Set<UUID>) -> Set<UUID> {
        guard !ids.isEmpty else { return [] }
        let planned = PlannedWorkoutStatus.planned.rawValue
        let rows = (try? context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && $0.status == planned }))) ?? []
        return Set(rows.map(\.id)).intersection(ids)
    }

    /// Pending reminder snoozes (`plan.remind.….snooze`) none of whose plans is still planned.
    static func staleReminderSnoozes(_ pending: [(identifier: String, planIds: [UUID])], planned: Set<UUID>) -> [String] {
        pending.filter { item in
            item.identifier.hasPrefix(NotificationIdentifiers.planReminder)
                && item.identifier.hasSuffix(NotificationIdentifiers.planReminderSnoozeSuffix)
                && !item.planIds.contains { planned.contains($0) }
        }.map(\.identifier)
    }

    /// Scheduled reminders (their one-off snoozes stay until they fire, or until their plan is no longer planned).
    static func isScheduledReminder(_ identifier: String) -> Bool {
        identifier.hasPrefix(NotificationIdentifiers.planReminder)
            && !identifier.hasSuffix(NotificationIdentifiers.planReminderSnoozeSuffix)
    }

    // MARK: Plan ready

    /// After every sync pull (foreground or background refresh): announces Claude plans for today or tomorrow that are
    /// new or changed (spec §8.4), unless the app is open. Always stores the new snapshot, of every plan from today on:
    /// a plan written days ahead is then already known when it rolls into tomorrow, and isn't announced at midnight.
    func detectPlanReady(now: Date = .now) async {
        let (prefs, timeZone) = settings()
        let today = DayKey.string(now, timeZone: timeZone)
        let rows = liveRows(from: today, to: Self.lastDate)
        let plans = reminderPlans(from: today, to: Self.lastDate)
        let after = PlanReadyDetector.snapshot(
            of: plans,
            updatedAt: Dictionary(rows.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { first, _ in first }),
            createdBy: Dictionary(rows.map { ($0.id, $0.createdBy) }, uniquingKeysWith: { first, _ in first }),
            content: Dictionary(rows.map { ($0.id, PlanReadyDetector.fingerprint(name: $0.name, doc: $0.docData)) },
                                uniquingKeysWith: { first, _ in first }))
        let events = PlanReadyDetector.events(before: PlanReadyDetector.load(defaults), after: after, plans: plans,
                                              now: now, timeZone: timeZone)
        PlanReadyDetector.store(after, in: defaults)
        guard !events.isEmpty, !isAppActive(), prefs.sendsPlanReady,
              NotificationDeviceSettings.deliversOnThisDevice(defaults), await center.settingsSnapshot().canSchedule else { return }
        for event in events { await center.add(PlanReadyDetector.request(for: event)) }
    }

    /// The user changed a plan in the app: remember it, so the sync echo does not announce it as "ready".
    func acknowledgeLocalEdit(_ plan: PlannedWorkout) {
        guard var snapshot = PlanReadyDetector.load(defaults) else { return }
        snapshot[plan.id.wireString] = PlanReadyEntry(updatedAt: plan.updatedAt, createdBy: plan.createdBy,
                                                      status: plan.status, startTime: plan.startTime,
                                                      content: PlanReadyDetector.fingerprint(name: plan.name, doc: plan.docData))
        PlanReadyDetector.store(snapshot, in: defaults)
    }

    /// Settings › "Send a test notification": arrives in 5 s (lock the phone to see it on the lock screen).
    func sendTestNotification() async {
        let content = UNMutableNotificationContent()
        content.title = "Eddy"
        content.body = "Notifications work on this iPhone."
        content.sound = .default
        await center.add(UNNotificationRequest(identifier: NotificationIdentifiers.test + UUID().uuidString, content: content,
                                               trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
    }

    // MARK: Sign-out

    /// Sign-out or account switch: every Eddy notification (GTG's included), pending or delivered, and the
    /// plan-ready memory.
    func removeAll() async {
        await gtg.queue.run {
            let pending = await self.center.pendingRequests().map(\.identifier).filter(NotificationIdentifiers.isEddy)
            self.center.removePending(pending)
            let delivered = await self.center.deliveredIdentifiers().filter(NotificationIdentifiers.isEddy)
            self.center.removeDelivered(delivered)
            self.defaults.removeObject(forKey: PlanReadyDetector.snapshotKey)
        }
    }
}
