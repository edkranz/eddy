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
}
