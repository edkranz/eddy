import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// The coordinator against an in-memory store and a fake center.
@MainActor
@Suite struct NotificationCoordinatorTests {
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
    /// Wed 7 Oct 2026, 12:00 AEDT.
    let wednesdayNoon = GTGTestSupport.utc("2026-10-07T01:00:00Z")

    func make() throws -> (NotificationCoordinator, FakeGTGCenter, ModelContext) {
        let context = try GTGTestSupport.container().mainContext
        let settings = UserSettings(id: UUID())
        settings.timezone = "Australia/Sydney"
        context.insert(settings)
        try context.save()
        let center = FakeGTGCenter()
        let defaults = makeDefaults()
        let gtg = GTGNotificationService(container: context.container, center: center, defaults: defaults)
        let permissions = NotificationPermissionService(center: center, defaults: defaults, readsActivities: false)
        let coordinator = NotificationCoordinator(container: context.container, center: center, defaults: defaults, gtg: gtg,
                                                  permissions: permissions)
        return (coordinator, center, context)
    }

    func planReady(_ center: FakeGTGCenter) -> [UNNotificationRequest] {
        center.pending.filter { $0.identifier.hasPrefix(NotificationIdentifiers.planReady) }
    }

    /// Finding: the snapshot only held today's and tomorrow's plans, so a Claude plan written days ahead was announced
    /// as "ready" at midnight, when it rolled into tomorrow.
    @Test func aPlanRollingIntoTomorrowIsNotAnnouncedAgain() async throws {
        let (coordinator, center, context) = try make()
        context.insert(PlannedWorkout(date: "2026-10-09", name: "Pull", createdBy: "claude", docData: docData))
        try context.save()
        await coordinator.detectPlanReady(now: wednesdayNoon)               // the baseline
        await coordinator.detectPlanReady(now: wednesdayNoon.addingTimeInterval(86_400))   // Thursday: Friday is tomorrow
        #expect(planReady(center).isEmpty)

        // A plan Claude writes for tomorrow is still news.
        context.insert(PlannedWorkout(date: "2026-10-09", name: "Push", createdBy: "claude", docData: docData))
        try context.save()
        await coordinator.detectPlanReady(now: wednesdayNoon.addingTimeInterval(86_400 + 3600))
        #expect(planReady(center).map(\.content.title) == ["Tomorrow's plan is ready"])
    }

    /// Four reminders over the next days, a 15-minute GTG program and 3 requests pending from elsewhere.
    func fill(_ context: ModelContext, _ center: FakeGTGCenter) throws {
        for (day, date) in ["2026-10-08", "2026-10-09"].enumerated() {
            for time in ["07:00", "18:00"] {
                let plan = PlannedWorkout(date: date, name: "Session \(day) \(time)", docData: docData)
                plan.startTime = time
                plan.remindBeforeMin = 30
                context.insert(plan)
            }
        }
        // One pending prompt per program and day (spec §4 D), so 30 programs (on distinct minutes) fill the budget.
        for minute in 0..<30 {
            context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: String(format: "06:%02d", minute),
                                      windowEnd: "22:00", intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        }
        try context.save()
        center.pending = (0..<3).map {
            UNNotificationRequest(identifier: "\(NotificationIdentifiers.personalRecord)\($0)", content: UNMutableNotificationContent(),
                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
        }
    }

    /// Finding: reminders and GTG each read, changed and wrote the categories; with iOS applying writes
    /// asynchronously one could drop the other's. One reschedule now writes them once, together.
    @Test func oneRescheduleWritesEveryCategoryInOneCall() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)

        await coordinator.rescheduleAll(now: wednesdayNoon)

        #expect(center.categoryWrites.count == 1)
        let ids = Set(center.categoryWrites.last?.map(\.identifier) ?? [])
        #expect(ids.contains(NotificationIdentifiers.planReminderCategory))
        #expect(ids.contains { NotificationIdentifiers.isGTGCategory($0) })
    }

    /// Battery: most reschedules change nothing. The second one reads the categories but does not write them again,
    /// and adds or removes no request.
    @Test func anUnchangedRescheduleWritesNothing() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        await coordinator.rescheduleAll(now: wednesdayNoon)
        let pending = center.pending.map(\.identifier)

        await coordinator.rescheduleAll(now: wednesdayNoon)

        #expect(center.categoryWrites.count == 1)
        #expect(coordinator.gtg.lastRescheduleChanges == 0)
        #expect(center.pending.map(\.identifier) == pending)
    }

    /// Finding: a GTG-only reschedule (after a GTG log) ran beside the coordinator's, so GTG could size its budget
    /// before the reminders were added and the total passed 60.
    @Test func overlappingReschedulesStayWithinTheBudget() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        center.yieldOnAdd = true

        async let all: Void = coordinator.rescheduleAll(now: wednesdayNoon)
        async let afterLog: Void = coordinator.rescheduleAll(reason: "gtg log", now: wednesdayNoon)
        async let direct: Void = coordinator.gtg.reschedule(now: wednesdayNoon)
        _ = await (all, afterLog, direct)

        #expect(center.maxPending <= NotificationBudget.maxPendingTotal)
        #expect(center.pending.count == NotificationBudget.maxPendingTotal)
    }

    /// Finding (Release only, every run): the overlap above lets either job reach the queue first, and under -O the
    /// direct GTG one did. GTG then filled the whole budget (no reminders pending yet), and the coordinator's reminder
    /// step added its 4 before the GTG step after it trimmed the prompts: 63 pending. The same order, made explicit.
    @Test func remindersAddedAfterAFullGTGScheduleStayWithinTheBudget() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        center.yieldOnAdd = true

        await coordinator.gtg.reschedule(now: wednesdayNoon)
        #expect(center.pending.count == NotificationBudget.maxPendingTotal - 1)   // no reminders yet: 3 + 56 prompts
        await coordinator.rescheduleAll(now: wednesdayNoon)

        #expect(center.maxPending <= NotificationBudget.maxPendingTotal)
        #expect(center.pending.count == NotificationBudget.maxPendingTotal)
        #expect(center.pending.filter { NotificationCoordinator.isScheduledReminder($0.identifier) }.count == 4)
    }

    /// TestFlight build 14 crashed at launch (an over-release inside `rescheduleAll`): the launch triggers (sign-in,
    /// activation with `skipIfRanWithin`, the data `onChange`s, a GTG log) overlap. Replays that burst many times, also
    /// while a recompute is running and right after one finished, so a Release + Address Sanitizer run catches it.
    @Test func overlappingLaunchTriggersNeverCrash() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        center.yieldOnAdd = true
        var refreshes = 0
        coordinator.onRescheduled = { _ in refreshes += 1 }
        for round in 0..<40 {
            async let signIn: Void = coordinator.rescheduleAll(reason: "sign-in", now: wednesdayNoon)
            async let activation: Void = coordinator.rescheduleAll(reason: "activation", now: wednesdayNoon,
                                                                   requestPermissionIfNeeded: true,
                                                                   startsGTGActivity: true, skipIfRanWithin: 5)
            async let plans: Void = coordinator.rescheduleAll(reason: "plans", now: wednesdayNoon)
            async let log: Void = coordinator.gtg.reschedule(now: wednesdayNoon)
            async let sets: Void = coordinator.rescheduleAll(reason: "gtg sets", now: wednesdayNoon, skipIfRanWithin: 5)
            _ = await (signIn, activation, plans, log, sets)
            if round.isMultiple(of: 3) {
                // Right after a run: the skip path, then one more behind it.
                await coordinator.rescheduleAll(reason: "activation", now: wednesdayNoon, skipIfRanWithin: 5)
                await coordinator.rescheduleAll(reason: "settings", now: wednesdayNoon)
            }
        }
        #expect(refreshes > 0)
        #expect(center.pending.count == NotificationBudget.maxPendingTotal)
    }

    // MARK: perf H4

    /// A GTG log fires several triggers at once (the set's query, the sync after it, the log itself): requests made
    /// before a recompute starts join it.
    @Test func concurrentRequestsCoalesceIntoOneRecompute() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        var refreshes: [Bool] = []
        coordinator.onRescheduled = { refreshes.append($0) }

        async let a: Void = coordinator.rescheduleAll(reason: "gtg sets", now: wednesdayNoon)
        async let b: Void = coordinator.rescheduleAll(reason: "gtg log", now: wednesdayNoon)
        async let c: Void = coordinator.rescheduleAll(reason: "activation", now: wednesdayNoon, startsGTGActivity: true)
        _ = await (a, b, c)

        #expect(coordinator.reschedulesRun == 1)
        #expect(refreshes == [true])                     // the flags are combined
        #expect(center.pending.count == NotificationBudget.maxPendingTotal)
    }

    /// A request made while a recompute runs gets one trailing run, which sees the newer data.
    @Test func aRequestDuringARecomputeGetsATrailingRun() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        center.yieldOnAdd = true
        let first = Task { await coordinator.rescheduleAll(now: wednesdayNoon) }
        while center.pending.count <= 3 { await Task.yield() }   // the first is adding its requests
        // `fill` adds 30 programs (one pending prompt per program and day): delete them all.
        for program in try context.fetch(FetchDescriptor<GTGProgram>()) { program.markDeleted() }
        try context.save()
        async let second: Void = coordinator.rescheduleAll(now: wednesdayNoon)
        async let third: Void = coordinator.rescheduleAll(now: wednesdayNoon)
        _ = await (second, third)
        await first.value

        #expect(coordinator.reschedulesRun == 2)
        #expect(center.gtgIDs.isEmpty)
    }

    /// Nothing changed: the second recompute removes and adds nothing (it used to remove all ~60 and add them back).
    @Test func anUnchangedScheduleTouchesNoRequest() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        await coordinator.rescheduleAll(now: wednesdayNoon)
        let before = center.pending.map(\.identifier)
        #expect(coordinator.gtg.lastRescheduleChanges > 0)

        await coordinator.rescheduleAll(now: wednesdayNoon.addingTimeInterval(1))
        #expect(coordinator.gtg.lastRescheduleChanges == 0)
        #expect(center.pending.map(\.identifier) == before)

        // A set logged now moves today's prompts (and their progress line), so those are replaced.
        let program = try #require(try context.fetch(FetchDescriptor<GTGProgram>()).first)
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: wednesdayNoon))
        try context.save()
        await coordinator.rescheduleAll(now: wednesdayNoon.addingTimeInterval(2))
        #expect(coordinator.gtg.lastRescheduleChanges > 0)
        #expect(center.pending.count == NotificationBudget.maxPendingTotal)
    }

    @Test func aRecentRecomputeStandsForTheLaunchsSecondTrigger() async throws {
        let (coordinator, center, context) = try make()
        try fill(context, center)
        await coordinator.rescheduleAll(reason: "sign-in", now: wednesdayNoon)
        var refreshes: [Bool] = []
        coordinator.onRescheduled = { refreshes.append($0) }
        await coordinator.rescheduleAll(reason: "activation", now: wednesdayNoon, startsGTGActivity: true, skipIfRanWithin: 60)
        #expect(coordinator.reschedulesRun == 1)
        #expect(refreshes == [true])
    }

    @Test func requestDiffKeepsUnchangedRequests() {
        func request(_ id: String, body: String, fireAt: Date?) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.body = body
            if let fireAt { content.userInfo = [PendingRequestDiff.fireAtKey: ISO8601.string(from: fireAt)] }
            return UNNotificationRequest(identifier: id, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false))
        }
        let pending = [request("a", body: "x", fireAt: t0), request("b", body: "x", fireAt: t0), request("c", body: "x", fireAt: nil)]
        let wanted = [request("a", body: "x", fireAt: t0), request("b", body: "y", fireAt: t0), request("c", body: "x", fireAt: nil),
                      request("d", body: "x", fireAt: t0)]
        let plan = PendingRequestDiff.plan(pending: pending + [request("e", body: "x", fireAt: t0)], wanted: wanted)
        #expect(plan.remove == ["e"])
        // b changed; c has a relative trigger and no named instant, so it cannot be proved the same; d is new.
        #expect(plan.add.map(\.identifier) == ["b", "c", "d"])
    }
}
