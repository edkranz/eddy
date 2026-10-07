import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct LiveWorkoutIntentTests {
    /// Finding: after a cold background launch for a lock-screen button the permission snapshot was still the
    /// default (no Time Sensitive) until a view refreshed it, so the rest-over alert lost Time Sensitive.
    @Test func anIntentReadsThePermissionsBeforeSchedulingTheRest() async {
        let center = FakeGTGCenter()
        center.timeSensitive = true
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        #expect(app.restAlertConfig().timeSensitive == false)

        await app.toggleRestPause(workoutId: UUID().uuidString)

        #expect(app.restAlertConfig().timeSensitive == true)
    }

    /// Finding: "Start" on a reminder for tomorrow (or a day-before reminder's snooze) started tomorrow's plan now.
    @Test func startFromAReminderOnlyStartsTodaysPlan() async throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        #expect(app.activeSession == nil)
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let today = TodayPlanner.localDateString(.now, timeZone: app.timeZone)
        let plan = PlannedWorkout(date: TodayPlanner.addDays(today, 1), name: "Pull", docData: doc)
        app.context.insert(plan)
        try app.context.save()

        await app.startPlanFromReminder([plan.id], isVariantGroup: false)

        #expect(app.activeSession == nil)
        #expect(plan.statusValue == .planned)
        #expect(app.pendingRoute == .today)
    }
}
