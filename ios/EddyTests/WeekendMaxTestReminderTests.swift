import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// Spec §6 (#16 - Max test reminders): one notification on Saturday at 09:00 local when a max test is due (a lift the
/// athlete opted into, or a GTG program), unless a plan on that weekend already covers it.
@MainActor
@Suite struct WeekendMaxTestReminderTests {
    let tz = GTGTestSupport.sydney
    /// Wed 21 Oct 2026, 12:00 AEDT. The coming Saturday is the 24th.
    let wednesday = GTGTestSupport.utc("2026-10-21T01:00:00Z")
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    func plan(_ date: String, status: PlannedWorkoutStatus = .planned, tests: Set<String> = [], noted: Set<String> = [],
              kind: PlanKind? = .strength) -> ReminderPlan {
        ReminderPlan(id: UUID(), name: "Weekend", date: date, status: status, startTime: nil, remindBeforeMin: nil,
                     variantGroup: nil, rationale: nil, exerciseCount: 1, setCount: 1, profileName: nil, kind: kind,
                     maxTestExerciseIds: tests, maxTestNotedExerciseIds: noted)
    }

    func request(lifts: [String] = [], gtg: [String] = [], plans: [ReminderPlan] = [], now: Date? = nil,
                 names: [String: String] = [:]) -> UNNotificationRequest? {
        NotificationScheduler.weekendMaxTestRequest(dueLifts: lifts, dueGTG: gtg, plans: plans, now: now ?? wednesday,
                                                    calendar: calendar, names: names)
    }

    func fireDate(_ request: UNNotificationRequest) -> Date? {
        (request.trigger as? UNCalendarNotificationTrigger).flatMap { calendar.date(from: $0.dateComponents) }
    }

    @Test func reminderIsSaturdayNineLocal() throws {
        let r = try #require(request(lifts: ["squat"]))
        #expect(r.identifier == "eddy.maxtest.weekend")
        let trigger = try #require(r.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.repeats == false)
        let parts = try #require(trigger.dateComponents as DateComponents?)
        #expect(parts.timeZone == tz)
        #expect([parts.year, parts.month, parts.day, parts.hour, parts.minute] == [2026, 10, 24, 9, 0])
        // 09:00 AEDT (+11).
        #expect(fireDate(r) == GTGTestSupport.utc("2026-10-23T22:00:00Z"))
    }

    @Test func aSaturdayBeforeNineIsToday_andAfterNineIsNextWeek() throws {
        let early = try #require(request(lifts: ["squat"], now: GTGTestSupport.utc("2026-10-23T20:30:00Z")))   // Sat 07:30
        #expect(fireDate(early) == GTGTestSupport.utc("2026-10-23T22:00:00Z"))
        let atNine = try #require(request(lifts: ["squat"], now: GTGTestSupport.utc("2026-10-23T22:00:00Z")))
        #expect(fireDate(atNine) == GTGTestSupport.utc("2026-10-30T22:00:00Z"))   // Sat 31 Oct 09:00 AEDT
        let sunday = try #require(request(lifts: ["squat"], now: GTGTestSupport.utc("2026-10-24T06:00:00Z")))
        #expect(fireDate(sunday) == GTGTestSupport.utc("2026-10-30T22:00:00Z"))
    }

    @Test func theTimeFollowsTheClockAcrossDaylightSaving() throws {
        // Sat 3 Apr 2027 09:00 is AEDT; the week after the change it is AEST (+10).
        let r = try #require(request(lifts: ["squat"], now: GTGTestSupport.utc("2027-04-07T01:00:00Z")))   // Wed 7 Apr, AEST
        #expect(fireDate(r) == GTGTestSupport.utc("2027-04-09T23:00:00Z"))   // Sat 10 Apr 09:00 AEST
    }

    @Test func noReminderWhenNothingIsDue() {
        #expect(request() == nil)
    }

    @Test func theBodyNamesWhatIsDue() throws {
        let r = try #require(request(lifts: ["squat", "bench"], gtg: ["pullups"],
                                     names: ["squat": "Back Squat", "bench": "Bench Press", "pullups": "Pull-ups"]))
        #expect(r.content.title == "Max tests due")
        #expect(r.content.body == "Back Squat, Bench Press and Pull-ups are due for a max test.")
        let one = try #require(request(lifts: ["squat"], names: ["squat": "Back Squat"]))
        #expect(one.content.title == "Max test due")
        #expect(one.content.body == "Back Squat is due for a max test.")
        // A lift that is also a GTG program is named once.
        let both = try #require(request(lifts: ["pullups"], gtg: ["pullups"], names: ["pullups": "Pull-ups"]))
        #expect(both.content.body == "Pull-ups is due for a max test.")
    }

    @Test func noReminderWhenAWeekendPlanCoversIt() {
        // A lift: a set marked as a max test, on the Saturday or the Sunday.
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-24", tests: ["squat"])]) == nil)
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-25", tests: ["squat"])]) == nil)
        // GTG: an item noted "Max test" (or a max-test set).
        #expect(request(gtg: ["pullups"], plans: [plan("2026-10-25", noted: ["pullups"])]) == nil)
        #expect(request(gtg: ["pullups"], plans: [plan("2026-10-24", tests: ["pullups"])]) == nil)
        // Every due item must be covered, across plans.
        #expect(request(lifts: ["squat"], gtg: ["pullups"],
                        plans: [plan("2026-10-24", tests: ["squat"]), plan("2026-10-25", noted: ["pullups"])]) == nil)
    }

    @Test func aReminderStillComesForWhatNoPlanCovers() throws {
        let covered = plan("2026-10-24", tests: ["squat"])
        let r = try #require(request(lifts: ["squat", "bench"], plans: [covered], names: ["bench": "Bench Press"]))
        #expect(r.content.body == "Bench Press is due for a max test.")

        // A note does not cover a lift, and a max-test set of another exercise covers nothing.
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-24", noted: ["squat"])]) != nil)
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-24", tests: ["bench"])]) != nil)
    }

    @Test func onlyThatWeekendsLivePlansCover() {
        let squat: Set<String> = ["squat"]
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-23", tests: squat)]) != nil)                  // Friday
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-26", tests: squat)]) != nil)                  // Monday
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-31", tests: squat)]) != nil)                  // next Saturday
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-24", status: .skipped, tests: squat)]) != nil)
        #expect(request(lifts: ["squat"], plans: [plan("2026-10-24", status: .started, tests: squat)]) == nil)
    }

    // MARK: Scheduling

    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"squat","sets":[{"type":"normal"}]}]}]}"#.utf8)

    /// A finished workout with a max-test squat set `days` days before Wednesday noon.
    func addSquatTest(_ context: ModelContext, daysBefore days: Int) throws {
        let at = wednesday.addingTimeInterval(-Double(days) * 86_400)
        let workout = Workout(name: "Test", startedAt: at, endedAt: at)
        context.insert(workout)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "squat", sort: 0)
        context.insert(wex)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, type: .failure, reps: 3, completedAt: at)
        set.isMaxTest = true
        context.insert(set)
        try context.save()
    }

    func make(maxTestReminders: Bool? = nil) throws -> (NotificationCoordinator, FakeGTGCenter, ModelContext) {
        let context = try GTGTestSupport.container().mainContext
        let settings = UserSettings(id: UUID())
        settings.timezone = "Australia/Sydney"
        if let maxTestReminders {
            var prefs = settings.notificationPrefs
            prefs.maxTestReminders = maxTestReminders
            settings.notifications = prefs.merged(into: settings.notifications)
        }
        context.insert(settings)
        context.insert(ExerciseSettings(exerciseId: "squat", maxTestIntervalDays: 14))
        context.insert(Exercise(id: "squat", name: "Back Squat", source: "curated"))
        try context.save()
        let center = FakeGTGCenter()
        let defaults = makeDefaults()
        let gtg = GTGNotificationService(container: context.container, center: center, defaults: defaults)
        let permissions = NotificationPermissionService(center: center, defaults: defaults, readsActivities: false)
        let coordinator = NotificationCoordinator(container: context.container, center: center, defaults: defaults, gtg: gtg,
                                                  permissions: permissions)
        return (coordinator, center, context)
    }

    func weekend(_ center: FakeGTGCenter) -> [UNNotificationRequest] {
        center.pending.filter { $0.identifier == NotificationIdentifiers.maxTestWeekend }
    }

    @Test func aRescheduleSchedulesTheSaturdayReminderForADueLift() async throws {
        let (coordinator, center, _) = try make()
        await coordinator.rescheduleAll(now: wednesday)
        let pending = weekend(center)
        #expect(pending.count == 1)
        #expect(pending.first.flatMap(fireDate) == GTGTestSupport.utc("2026-10-23T22:00:00Z"))
        #expect(pending.first?.content.body == "Back Squat is due for a max test.")
    }

    @Test func noReminderWhenSettingOff() async throws {
        let (coordinator, center, _) = try make(maxTestReminders: false)
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    @Test func turningTheSettingOffRemovesThePendingReminder() async throws {
        let (coordinator, center, context) = try make()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).count == 1)

        let row = try #require(try context.fetch(FetchDescriptor<UserSettings>()).first)
        var prefs = row.notificationPrefs
        prefs.maxTestReminders = false
        row.notifications = prefs.merged(into: row.notifications)
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    @Test func noReminderWithoutPermissionOrWhenTheMasterSwitchIsOff() async throws {
        let (denied, deniedCenter, _) = try make()
        deniedCenter.status = .denied
        await denied.rescheduleAll(now: wednesday)
        #expect(weekend(deniedCenter).isEmpty)

        let (coordinator, center, context) = try make()
        let row = try #require(try context.fetch(FetchDescriptor<UserSettings>()).first)
        var prefs = row.notificationPrefs
        prefs.enabled = false
        row.notifications = prefs.merged(into: row.notifications)
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    @Test func aWeekendPlanWithAMaxTestSetCoversTheLift() async throws {
        let (coordinator, center, context) = try make()
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"squat","sets":[{"type":"failure","max_test":true}]}]}]}"#.utf8)
        context.insert(PlannedWorkout(date: "2026-10-24", name: "Squat test", createdBy: "claude", docData: doc))
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    @Test func aGTGProgramDueForAMaxTestAlsoTriggersIt() async throws {
        let (coordinator, center, context) = try make()
        for row in try context.fetch(FetchDescriptor<ExerciseSettings>()) { row.deletedAt = wednesday }
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, now: wednesday))
        context.insert(Exercise(id: "pullups", name: "Pull-ups", source: "curated"))
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).first?.content.body == "Pull-ups is due for a max test.")
    }

    @Test func aTestedLiftNoLongerTriggersIt() async throws {
        let (coordinator, center, context) = try make()
        let workout = Workout(name: "Test", startedAt: wednesday, endedAt: wednesday)
        context.insert(workout)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "squat", sort: 0)
        context.insert(wex)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, type: .failure, reps: 3, completedAt: wednesday)
        set.isMaxTest = true
        context.insert(set)
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    /// Due is judged on Saturday, not at the reschedule: a 28-day lift tested Sat 26 Sep is 25 days on Wednesday and
    /// falls due at midnight on Sat 24 Oct.
    @Test func aLiftThatFallsDueBeforeSaturdayGetsTheReminder() async throws {
        let (coordinator, center, context) = try make()
        for row in try context.fetch(FetchDescriptor<ExerciseSettings>()) { row.maxTestIntervalDays = 28 }
        try addSquatTest(context, daysBefore: 25)
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).count == 1)
        #expect(weekend(center).first?.content.body == "Back Squat is due for a max test.")
    }

    @Test func aLiftTestedTwoDaysAgoGetsNoReminder() async throws {
        let (coordinator, center, context) = try make()
        for row in try context.fetch(FetchDescriptor<ExerciseSettings>()) { row.maxTestIntervalDays = 28 }
        try addSquatTest(context, daysBefore: 2)
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).isEmpty)
    }

    @Test func aGTGProgramThatFallsDueBeforeSaturdayGetsTheReminder() async throws {
        let (coordinator, center, context) = try make()
        for row in try context.fetch(FetchDescriptor<ExerciseSettings>()) { row.deletedAt = wednesday }
        context.insert(Exercise(id: "pullups", name: "Pull-ups", source: "curated"))
        // Tested 12 days ago on a 14-day interval: not due now, due by Saturday (the 15th day).
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, currentMax: 10,
                                  maxTestedAt: wednesday.addingTimeInterval(-12 * 86_400), now: wednesday))
        try context.save()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).first?.content.body == "Pull-ups is due for a max test.")
    }

    @Test func signOutClearsIt() async throws {
        let (coordinator, center, _) = try make()
        await coordinator.rescheduleAll(now: wednesday)
        #expect(weekend(center).count == 1)
        await coordinator.removeAll()
        #expect(weekend(center).isEmpty)
        #expect(NotificationIdentifiers.isEddy(NotificationIdentifiers.maxTestWeekend))
    }

    @Test func theSettingDefaultsOnAndRoundTrips() throws {
        #expect(NotificationPrefs().maxTestReminders)
        #expect(NotificationPrefs(json: Data("{}".utf8)).maxTestReminders)
        #expect(NotificationPrefs().sendsMaxTestReminder)

        let raw = Data(#"{"future":{"x":1},"max_tests":{"other":true}}"#.utf8)
        var prefs = NotificationPrefs(json: raw)
        prefs.maxTestReminders = false
        #expect(!prefs.sendsMaxTestReminder)
        let merged = prefs.merged(into: raw)
        let object = try #require(try JSONDecoder().decode(JSONValue.self, from: merged).objectValue)
        #expect(object["max_tests"]?.objectValue?["weekend_reminder"] == .bool(false))
        #expect(object["max_tests"]?.objectValue?["other"] == .bool(true))
        #expect(object["future"] == .object(["x": .number(1)]))
        #expect(!NotificationPrefs(json: merged).maxTestReminders)

        var master = NotificationPrefs()
        master.enabled = false
        #expect(!master.sendsMaxTestReminder)
    }
}
