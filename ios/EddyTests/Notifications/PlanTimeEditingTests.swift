import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct PlanTimeEditingTests {
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_max":8}]}]}]}"#.utf8)

    @Test func setTimeFollowsTheServerRules() throws {
        let host = FakeWorkoutHost()
        let plan = PlannedWorkout(date: "2026-10-05", name: "Push A", docData: docData)
        let actions = TodayActions(host: host)
        try actions.setTime(plan, startTime: "17:30", remindBeforeMin: 30)
        #expect(plan.startTime == "17:30")
        #expect(plan.remindBeforeMin == 30)
        #expect(plan.needsSync)
        #expect(host.syncs == 1)
        #expect(throws: TodayActionError.reminderNeedsTime) { try actions.setTime(plan, startTime: nil, remindBeforeMin: 15) }
        #expect(throws: TodayActionError.invalidTime) { try actions.setTime(plan, startTime: "5pm", remindBeforeMin: nil) }
        try actions.setTime(plan, startTime: "17:30", remindBeforeMin: 30)   // unchanged: no sync
        #expect(host.syncs == 1)
        plan.statusValue = .started
        #expect(throws: TodayActionError.notStartable(.started)) { try actions.setTime(plan, startTime: nil, remindBeforeMin: nil) }
    }

    @Test func theDraftPrefillsTheDefaultReminderOnlyForANewTime() {
        var untimed = PlanTimeDraft(startTime: nil, remindBeforeMin: nil, defaultReminder: 45)
        #expect(!untimed.hasTime)
        #expect(untimed.result.startTime == nil)
        untimed.setHasTime(true)
        #expect(untimed.reminder == 45)
        #expect(untimed.result.startTime == "17:00")
        untimed.setHasTime(false)
        #expect(untimed.result.remindBeforeMin == nil)   // no time, no reminder

        // The plan's own values win, including "no reminder".
        let timed = PlanTimeDraft(startTime: "06:30", remindBeforeMin: nil, defaultReminder: 45)
        #expect(timed.result.startTime == "06:30")
        #expect(timed.result.remindBeforeMin == nil)
        let withReminder = PlanTimeDraft(startTime: "06:30", remindBeforeMin: 1440, defaultReminder: 45)
        #expect(withReminder.result.remindBeforeMin == 1440)
    }
}

@MainActor
@Suite struct NotificationPermissionServiceTests {
    @Test func explainsFirstAndAsksIOSOnlyOnTurnOn() async {
        let center = FakeGTGCenter()
        center.status = .notDetermined
        let defaults = makeDefaults()
        let service = NotificationPermissionService(center: center, defaults: defaults, readsActivities: false, clock: { t0 })
        await service.requestIfUndetermined(reason: .workout)
        #expect(service.pendingExplanation == .workout)
        #expect(center.authorizationRequests == 0)
        await service.request()
        #expect(center.authorizationRequests == 1)
        #expect(service.pendingExplanation == nil)
        #expect(service.snapshot.status == .authorized)
        // Decided: never explained again.
        await service.requestIfUndetermined(reason: .gtgProgram)
        #expect(service.pendingExplanation == nil)
    }

    @Test func notNowWaitsSevenDays() async {
        let center = FakeGTGCenter()
        center.status = .notDetermined
        let defaults = makeDefaults()
        var now = t0
        let service = NotificationPermissionService(center: center, defaults: defaults, readsActivities: false, clock: { now })
        await service.requestIfUndetermined(reason: .gtgProgram)
        service.notNow()
        await service.requestIfUndetermined(reason: .gtgProgram)
        #expect(service.pendingExplanation == nil)
        now = t0.addingTimeInterval(8 * 86_400)
        await service.requestIfUndetermined(reason: .gtgProgram)
        #expect(service.pendingExplanation == .gtgProgram)
    }

    @Test func aChangeInPermissionIsReported() async {
        let center = FakeGTGCenter()
        let service = NotificationPermissionService(center: center, defaults: makeDefaults(), readsActivities: false)
        var changes = 0
        service.onChange = { changes += 1 }
        // The first read is the baseline (it used to "change" from the placeholder and fire a launch reschedule).
        await service.refresh()
        await service.refresh()
        #expect(changes == 0)
        center.status = .denied
        await service.refresh()
        #expect(changes == 1)
        #expect(!service.snapshot.canSchedule)
    }
}

@Suite struct EddyNotificationDelegateTests {
    @Test func routesTapsByCategory() {
        let program = GTGPromptProgram(programId: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)
        #expect(EddyNotificationDelegate.route(identifier: "eddy.rest-timer", category: "", programs: nil) == .liveWorkout)
        #expect(EddyNotificationDelegate.route(identifier: "gtg.1", category: "GTG_PROMPT.r5", programs: [program])
                == .gtgProgram(program.programId))
        #expect(EddyNotificationDelegate.route(identifier: "gtg.1", category: "GTG_PROMPT.multi", programs: [program, program]) == .today)
        #expect(EddyNotificationDelegate.route(identifier: "plan.remind.x", category: "PLAN_REMINDER", programs: nil) == .today)
        #expect(EddyNotificationDelegate.route(identifier: "plan.ready.x", category: "", programs: nil) == .today)
        #expect(EddyNotificationDelegate.route(identifier: "other", category: "", programs: nil) == nil)
    }

    @Test func foregroundShowsGTGPromptsAndHidesTheRest() {
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "gtg.1", category: "GTG_PROMPT.r5") == [.banner, .list, .sound])
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "gtgsnooze.1", category: "GTG_PROMPT.multi") == [.banner, .list, .sound])
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "plan.remind.x", category: "PLAN_REMINDER") == [])
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "plan.ready.x", category: "") == [])
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "gtghold.x", category: "") == [])
        #expect(EddyNotificationDelegate.foregroundOptions(identifier: "eddy.rest-timer", category: "") == [])
    }

    @Test func everyPrefixIsCoveredBySignOut() {
        for id in ["eddy.rest-timer", "eddy.hold-timer.1", "gtg.1", "gtgretry.x", "gtgtest.x", "gtgsnooze.1", "gtghold.p",
                   "plan.remind.p", "plan.remind.p.snooze", "plan.ready.p", "eddy.test.x"] {
            #expect(NotificationIdentifiers.isEddy(id), "\(id)")
        }
        #expect(!NotificationIdentifiers.isEddy("rest-timer"))
        #expect(NotificationIdentifiers.isGTG("gtgsnooze.1") && NotificationIdentifiers.isGTG("gtghold.p"))
        #expect(!NotificationIdentifiers.isGTG("plan.remind.p"))
    }
}
