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
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "06:00", windowEnd: "22:00",
                                  intervalMin: 15, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        try context.save()
        center.pending = (0..<3).map {
            UNNotificationRequest(identifier: "\(NotificationIdentifiers.guidedPrefix)\($0)", content: UNMutableNotificationContent(),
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
}
