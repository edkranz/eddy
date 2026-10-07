import Foundation
import Testing
import UserNotifications
@testable import Eddy

@Suite @MainActor struct WorkoutReminderSchedulerTests {
    let tz = GTGTestSupport.sydney
    /// Mon 5 Oct 2026, 09:00 AEDT.
    let now = GTGTestSupport.utc("2026-10-04T22:00:00Z")

    func plan(_ name: String = "Push A", date: String = "2026-10-05", start: String? = "17:30", remind: Int? = 30,
              status: PlannedWorkoutStatus = .planned, group: String? = nil, profile: String? = nil,
              rationale: String? = "Chest 94%, shoulders 91% recovered.") -> ReminderPlan {
        ReminderPlan(id: UUID(), name: name, date: date, status: status, startTime: start, remindBeforeMin: remind,
                     variantGroup: group, rationale: rationale, exerciseCount: 6, setCount: 18, profileName: profile)
    }

    @Test func oneTimedPlanRemindsBeforeItsStart() throws {
        let p = plan()
        let requests = WorkoutReminderScheduler.requests(plans: [p], now: now, timeZone: tz)
        let r = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(r.identifier == "plan.remind.\(p.id.wireString)")
        #expect(r.fireDate == GTGTestSupport.utc("2026-10-05T06:00:00Z"))   // 17:00 AEDT
        #expect(r.startsAt == GTGTestSupport.utc("2026-10-05T06:30:00Z"))
        #expect(r.title.hasPrefix("Push A at "))
        #expect(r.body == "Chest 94%, shoulders 91% recovered.")
        #expect(r.planIds == [p.id])
    }

    @Test func untimedPlansAndPlansWithoutAReminderSendNothing() {
        let requests = WorkoutReminderScheduler.requests(
            plans: [plan(start: nil, remind: nil), plan(start: "18:00", remind: nil)], now: now, timeZone: tz)
        #expect(requests.isEmpty)
    }

    @Test(arguments: [PlannedWorkoutStatus.started, .done, .skipped])
    func onlyPlannedPlansRemind(status: PlannedWorkoutStatus) {
        #expect(WorkoutReminderScheduler.requests(plans: [plan(status: status)], now: now, timeZone: tz).isEmpty)
    }

    @Test func aReminderAlreadyInThePastIsDropped() {
        #expect(WorkoutReminderScheduler.requests(plans: [plan(start: "09:10", remind: 30)], now: now, timeZone: tz).isEmpty)
    }

    @Test func atStartAndTheDayBefore() throws {
        let atStart = try #require(WorkoutReminderScheduler.requests(plans: [plan(remind: 0, rationale: nil)], now: now, timeZone: tz).first)
        #expect(atStart.title == "Push A starts now")
        #expect(atStart.body == "6 exercises · 18 sets")
        let dayBefore = try #require(WorkoutReminderScheduler.requests(
            plans: [plan(date: "2026-10-06", remind: 1440)], now: now, timeZone: tz).first)
        #expect(dayBefore.title.hasPrefix("Tomorrow: Push A at "))
        #expect(dayBefore.fireDate == GTGTestSupport.utc("2026-10-05T06:30:00Z"))
    }

    /// Finding: "Start" on a reminder that fires the day before started tomorrow's plan there and then. A day-before
    /// reminder uses a category without Start.
    @Test func aDayBeforeReminderOffersNoStart() throws {
        let dayBefore = try #require(WorkoutReminderScheduler.requests(
            plans: [plan(date: "2026-10-06", remind: 1440)], now: now, timeZone: tz).first)
        #expect(dayBefore.isDayBefore)
        let content = WorkoutReminderScheduler.notificationRequest(for: dayBefore, timeZone: tz).content
        #expect(content.categoryIdentifier == NotificationIdentifiers.planReminderDayBeforeCategory)
        let sameDay = try #require(WorkoutReminderScheduler.requests(plans: [plan()], now: now, timeZone: tz).first)
        #expect(!sameDay.isDayBefore)
        #expect(WorkoutReminderScheduler.notificationRequest(for: sameDay, timeZone: tz).content.categoryIdentifier
                == NotificationIdentifiers.planReminderCategory)

        let categories = WorkoutReminderScheduler.categories(snoozeMin: 20)
        let ahead = try #require(categories.first { $0.identifier == NotificationIdentifiers.planReminderDayBeforeCategory })
        #expect(ahead.actions.map(\.identifier) == [WorkoutReminderScheduler.snoozeActionID, WorkoutReminderScheduler.skipActionID])
        #expect(categories.contains { $0.identifier == NotificationIdentifiers.planReminderCategory })
        #expect(NotificationIdentifiers.isPlanReminderCategory(NotificationIdentifiers.planReminderDayBeforeCategory))
        #expect(NotificationIdentifiers.isPlanReminderCategory(NotificationIdentifiers.planReminderCategory))
        #expect(!NotificationIdentifiers.isPlanReminderCategory(NotificationIdentifiers.gtgCategory))
    }

    @Test func variantsShareOneReminderAtTheEarliestTime() throws {
        let gym = plan("Pull", start: "17:30", remind: 30, group: "2026-10-05", profile: "Gym")
        let home = plan("Pull", start: "18:00", remind: 60, group: "2026-10-05", profile: "Home")
        let requests = WorkoutReminderScheduler.requests(plans: [gym, home], now: now, timeZone: tz)
        let r = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(r.identifier == "plan.remind.2026-10-05.2026-10-05")   // date, then group
        #expect(r.fireDate == GTGTestSupport.utc("2026-10-05T06:00:00Z"))   // both 17:00
        #expect(r.isVariantGroup)
        #expect(Set(r.planIds) == [gym.id, home.id])
        #expect(r.body == "Pull (Gym) or Pull (Home): open Eddy to pick.")
        #expect(r.title.hasPrefix("Today's session at "))
    }

    @Test(arguments: [PlannedWorkoutStatus.started, .done])
    func aStartedOrDoneVariantSilencesTheRestOfItsGroup(status: PlannedWorkoutStatus) {
        let gym = plan("Pull", start: "17:30", remind: 30, status: status, group: "2026-10-05", profile: "Gym")
        let home = plan("Pull", start: "18:00", remind: 60, group: "2026-10-05", profile: "Home")
        #expect(WorkoutReminderScheduler.requests(plans: [gym, home], now: now, timeZone: tz).isEmpty)
        // A skipped variant does not: the other one may still happen, and reminds on its own.
        let skipped = plan("Pull", start: "17:30", remind: 30, status: .skipped, group: "2026-10-05", profile: "Gym")
        #expect(WorkoutReminderScheduler.requests(plans: [skipped, home], now: now, timeZone: tz).map(\.planIds) == [[home.id]])
    }

    @Test func aGroupLabelReusedOnAnotherDayKeepsItsOwnReminder() {
        let plans = [plan("A", date: "2026-10-05", group: "pull"), plan("B", date: "2026-10-05", group: "pull"),
                     plan("C", date: "2026-10-06", group: "pull"), plan("D", date: "2026-10-06", group: "pull")]
        let ids = WorkoutReminderScheduler.requests(plans: plans, now: now, timeZone: tz).map(\.identifier)
        #expect(Set(ids) == ["plan.remind.2026-10-05.pull", "plan.remind.2026-10-06.pull"])
    }

    @Test func snoozesOfPlansNoLongerPlannedAreRemoved() {
        let live = UUID()
        let gone = UUID()
        let pending: [(identifier: String, planIds: [UUID])] = [
            ("plan.remind.a.snooze", [gone]),
            ("plan.remind.b.snooze", [live, gone]),   // a variant group with one variant still planned
            ("plan.remind.c", [gone]),                 // scheduled reminders are replaced by the reschedule itself
            ("gtgsnooze.1", []),
        ]
        #expect(NotificationCoordinator.staleReminderSnoozes(pending, planned: [live]) == ["plan.remind.a.snooze"])
    }

    @Test func twoSeparateSessionsOnOneDayRemindSeparately() {
        let run = plan("Run", start: "07:00", remind: 0)
        let lift = plan("Lift", start: "17:30", remind: 30)
        let requests = WorkoutReminderScheduler.requests(plans: [run, lift], now: GTGTestSupport.utc("2026-10-04T19:00:00Z"), timeZone: tz)
        #expect(requests.map(\.planIds) == [[run.id], [lift.id]])
    }

    @Test func onlyTheNextFewDaysAreScheduled() {
        #expect(WorkoutReminderScheduler.requests(plans: [plan(date: "2026-10-09")], now: now, timeZone: tz).isEmpty)
        #expect(WorkoutReminderScheduler.requests(plans: [plan(date: "2026-10-08")], now: now, timeZone: tz).count == 1)
    }

    @Test func requestsUseTheReminderCategoryAndCarryThePlans() throws {
        let p = plan()
        let r = try #require(WorkoutReminderScheduler.requests(plans: [p], now: now, timeZone: tz).first)
        let request = WorkoutReminderScheduler.notificationRequest(for: r, timeZone: tz)
        #expect(request.content.categoryIdentifier == "PLAN_REMINDER")
        #expect(WorkoutReminderScheduler.planIds(from: request.content.userInfo) == [p.id])
        // nextTriggerDate() reads the real clock, so compare the trigger's own components instead.
        #expect((request.trigger as? UNCalendarNotificationTrigger)?.dateComponents.date == r.fireDate)
        let category = WorkoutReminderScheduler.category(snoozeMin: 20)
        #expect(category.actions.map(\.title) == ["Start", "In 20 min", "Skip today"])
        #expect(category.actions[0].options.contains(.foreground))
        #expect(category.actions[2].options.contains(.destructive))
        let snooze = WorkoutReminderScheduler.snoozeRequest(from: request.content, identifier: request.identifier, minutes: 20)
        #expect(snooze.identifier == request.identifier + ".snooze")
        #expect(!NotificationCoordinator.isScheduledReminder(snooze.identifier))
        #expect(NotificationCoordinator.isScheduledReminder(request.identifier))
    }
}

@Suite struct PlanReadyDetectorTests {
    let tz = GTGTestSupport.sydney
    let now = GTGTestSupport.utc("2026-10-04T22:00:00Z")   // Mon 09:00 AEDT

    func plan(_ id: UUID = UUID(), date: String = "2026-10-05", start: String? = nil, remind: Int? = nil,
              status: PlannedWorkoutStatus = .planned) -> ReminderPlan {
        ReminderPlan(id: id, name: "Pull + core", date: date, status: status, startTime: start, remindBeforeMin: remind,
                     variantGroup: nil, rationale: "Lats 92% recovered.", exerciseCount: 4, setCount: 12, profileName: nil)
    }

    func snapshot(_ plans: [ReminderPlan], updated: Date = t0, by: String = "claude", content: String = "v1") -> [String: PlanReadyEntry] {
        PlanReadyDetector.snapshot(of: plans, updatedAt: Dictionary(uniqueKeysWithValues: plans.map { ($0.id, updated) }),
                                   createdBy: Dictionary(uniqueKeysWithValues: plans.map { ($0.id, by) }),
                                   content: Dictionary(uniqueKeysWithValues: plans.map { ($0.id, content) }))
    }

    @Test func firstRunOnlyRecordsABaseline() {
        let p = [plan()]
        #expect(PlanReadyDetector.events(before: nil, after: snapshot(p), plans: p, now: now, timeZone: tz).isEmpty)
    }

    @Test func aNewClaudePlanForTodayIsAnnounced() throws {
        let p = plan(start: "17:30", remind: 30)
        let events = PlanReadyDetector.events(before: [:], after: snapshot([p]), plans: [p], now: now, timeZone: tz)
        let e = try #require(events.first)
        #expect(e.identifier == "plan.ready.\(p.id.wireString)")
        #expect(e.title == "Today's plan is ready")
        #expect(e.body.hasPrefix("Pull + core at "))
        #expect(e.body.contains("reminder 30 min before."))
        #expect(e.body.hasSuffix("Lats 92% recovered."))
    }

    @Test func tomorrowAndUntimedCopy() throws {
        let tomorrow = plan(date: "2026-10-06", start: "07:00")
        let e = try #require(PlanReadyDetector.events(before: [:], after: snapshot([tomorrow]), plans: [tomorrow], now: now, timeZone: tz).first)
        #expect(e.title == "Tomorrow's plan is ready")
        #expect(!e.body.contains("Lats"))
        let untimed = plan()
        let u = try #require(PlanReadyDetector.events(before: [:], after: snapshot([untimed]), plans: [untimed], now: now, timeZone: tz).first)
        #expect(u.body == "Pull + core. Lats 92% recovered.")
    }

    @Test func unchangedUserOrNotPlannedPlansAreSilent() {
        let p = plan()
        #expect(PlanReadyDetector.events(before: snapshot([p]), after: snapshot([p]), plans: [p], now: now, timeZone: tz).isEmpty)
        #expect(PlanReadyDetector.events(before: [:], after: snapshot([p], by: "user"), plans: [p], now: now, timeZone: tz).isEmpty)
        let skipped = plan(status: .skipped)
        #expect(PlanReadyDetector.events(before: [:], after: snapshot([skipped]), plans: [skipped], now: now, timeZone: tz).isEmpty)
        let later = plan(date: "2026-10-07")
        #expect(PlanReadyDetector.events(before: [:], after: snapshot([later]), plans: [later], now: now, timeZone: tz).isEmpty)
    }

    @Test func aPlanWhoseSessionChangedIsAnnouncedAgain() {
        let p = plan()
        let events = PlanReadyDetector.events(before: snapshot([p]),
                                              after: snapshot([p], updated: t0.addingTimeInterval(60), content: "v2"),
                                              plans: [p], now: now, timeZone: tz)
        #expect(events.count == 1)
    }

    @Test func aTimeReminderOrStatusOnlyEditIsSilent() {
        // e.g. the user's own "Time and reminder…" edit on another device, synced here.
        let before = plan()
        let after = plan(before.id, start: "17:30", remind: 30)
        #expect(PlanReadyDetector.events(before: snapshot([before]), after: snapshot([after], updated: t0.addingTimeInterval(60)),
                                         plans: [after], now: now, timeZone: tz).isEmpty)
        // A snapshot stored by an earlier build (no content) only becomes the new baseline.
        let legacy = [before.id.wireString: PlanReadyEntry(updatedAt: t0, createdBy: "claude", status: "planned", startTime: nil)]
        #expect(PlanReadyDetector.events(before: legacy, after: snapshot([before], content: "v2"), plans: [before],
                                         now: now, timeZone: tz).isEmpty)
    }

    @Test func theFingerprintIgnoresKeyOrderButNotContent() {
        let a = Data(#"{"v":1,"blocks":[{"kind":"main","items":[]}]}"#.utf8)
        let b = Data(#"{"blocks":[{"items":[],"kind":"main"}],"v":1}"#.utf8)
        let c = Data(#"{"v":1,"blocks":[{"kind":"cooldown","items":[]}]}"#.utf8)
        #expect(PlanReadyDetector.fingerprint(name: "Pull", doc: a) == PlanReadyDetector.fingerprint(name: "Pull", doc: b))
        #expect(PlanReadyDetector.fingerprint(name: "Pull", doc: a) != PlanReadyDetector.fingerprint(name: "Pull", doc: c))
        #expect(PlanReadyDetector.fingerprint(name: "Pull", doc: a) != PlanReadyDetector.fingerprint(name: "Push", doc: a))
    }

    @Test func noPlanReadyWhenTheReminderFiresWithin15Minutes() {
        let p = plan(start: "09:40", remind: 30)   // reminder 09:10, 10 min from now
        #expect(PlanReadyDetector.events(before: [:], after: snapshot([p]), plans: [p], now: now, timeZone: tz).isEmpty)
    }

    @Test func theSnapshotRoundTripsThroughDefaults() {
        let defaults = makeDefaults()
        #expect(PlanReadyDetector.load(defaults) == nil)
        let s = snapshot([plan()])
        PlanReadyDetector.store(s, in: defaults)
        #expect(PlanReadyDetector.load(defaults) == s)
    }
}
