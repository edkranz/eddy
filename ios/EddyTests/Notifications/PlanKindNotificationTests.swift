import Foundation
import Testing
import UserNotifications
@testable import Eddy

/// Reminders and "plan ready" for rest days and runs (rest-and-run spec §5).
@Suite @MainActor struct PlanKindNotificationTests {
    let tz = GTGTestSupport.sydney
    /// Mon 5 Oct 2026, 09:00 AEDT.
    let now = GTGTestSupport.utc("2026-10-04T22:00:00Z")
    let easy = RunDoc(type: .easy, distanceKm: 8, durationMin: 45, pace: .init(from: "5:15", to: "5:30"))

    func plan(_ kind: PlanKind?, date: String = "2026-10-05", start: String? = "17:30", remind: Int? = 30,
              rationale: String? = nil, run: RunDoc? = nil, note: String? = nil, units: UnitSystem = .metric) -> ReminderPlan {
        ReminderPlan(id: UUID(), name: "Plan", date: date, status: .planned, startTime: start, remindBeforeMin: remind,
                     variantGroup: nil, rationale: rationale, exerciseCount: 0, setCount: 0, profileName: nil,
                     kind: kind, run: run, restNote: note, units: units)
    }

    // MARK: Reminders

    @Test func aRunRemindsWithItsTypeDistanceAndTargetsAndNoStart() throws {
        let p = plan(.run, run: easy)
        let r = try #require(WorkoutReminderScheduler.requests(plans: [p], now: now, timeZone: tz).first)
        #expect(r.title.hasPrefix("Easy run 8 km at "))
        #expect(r.body == "8 km · 45 min · 5:15–5:30/km")
        #expect(r.isRun)
        let content = WorkoutReminderScheduler.content(for: r)
        // The day-before style category: In N min and Skip, no Start.
        #expect(content.categoryIdentifier == NotificationIdentifiers.planReminderDayBeforeCategory)
        let actions = WorkoutReminderScheduler.dayBeforeCategory(snoozeMin: 15).actions.map(\.identifier)
        #expect(actions == [WorkoutReminderScheduler.snoozeActionID, WorkoutReminderScheduler.skipActionID])
    }

    @Test func aRunsReminderCopyFollowsUnitsAndFallsBackToItsDescription() throws {
        let miles = try #require(WorkoutReminderScheduler.requests(plans: [plan(.run, run: easy, units: .imperial)], now: now, timeZone: tz).first)
        // 8 km is 4.97 mi: distances keep two decimals everywhere (`UnitFormatter.distance`).
        #expect(miles.title.hasPrefix("Easy run 4.97 mi at "))
        #expect(miles.body == "4.97 mi · 45 min · 8:26–8:51/mi")
        let intervals = RunDoc(type: .intervals, description: "6 × 800 m @ 5k pace")
        let r = try #require(WorkoutReminderScheduler.requests(plans: [plan(.run, remind: 0, run: intervals)], now: now, timeZone: tz).first)
        #expect(r.title == "Intervals starts now")
        #expect(r.body == "6 × 800 m @ 5k pace")
        let withReason = try #require(WorkoutReminderScheduler.requests(
            plans: [plan(.run, rationale: "Legs are fresh.", run: easy)], now: now, timeZone: tz).first)
        #expect(withReason.body == "Legs are fresh.")
    }

    @Test func aStrengthReminderKeepsStart() throws {
        let r = try #require(WorkoutReminderScheduler.requests(plans: [plan(.strength)], now: now, timeZone: tz).first)
        #expect(!r.isRun)
        #expect(WorkoutReminderScheduler.content(for: r).categoryIdentifier == NotificationIdentifiers.planReminderCategory)
        #expect(r.title.hasPrefix("Plan at "))
    }

    @Test func restDaysAndUnknownKindsRemindNothing() {
        #expect(WorkoutReminderScheduler.requests(plans: [plan(.rest), plan(nil)], now: now, timeZone: tz).isEmpty)
    }

    // MARK: Plan ready

    @Test func planReadyForARestDay() {
        let tomorrow = PlanReadyDetector.event(for: plan(.rest, date: "2026-10-06", start: nil, remind: nil,
                                                         note: "Walk 30 min, mobility optional"), isToday: false)
        #expect(tomorrow.title == "Tomorrow: Rest day")
        #expect(tomorrow.body == "Walk 30 min, mobility optional.")
        let today = PlanReadyDetector.event(for: plan(.rest, start: nil, remind: nil, rationale: "Four days in a row."),
                                            isToday: true)
        #expect(today.title == "Today: Rest day")
        #expect(today.body == "No training planned. Four days in a row.")
    }

    @Test func planReadyForARun() {
        let event = PlanReadyDetector.event(for: plan(.run, date: "2026-10-06", start: "06:30", remind: 30, run: easy),
                                            isToday: false)
        #expect(event.title == "Tomorrow: Easy run 8 km at \(PlanTime.display("06:30"))")
        #expect(event.body == "8 km · 45 min · 5:15–5:30/km, reminder 30 min before.")
        let untimed = PlanReadyDetector.event(for: plan(.run, start: nil, remind: nil, run: RunDoc(type: .long, durationMin: 90)),
                                              isToday: true)
        #expect(untimed.title == "Today: Long run")
        #expect(untimed.body == "1 h 30 min.")
    }

    @Test func aNewClaudeRestDayIsAnnounced() {
        let p = plan(.rest, date: "2026-10-06", start: nil, remind: nil)
        let after = PlanReadyDetector.snapshot(of: [p], updatedAt: [:], createdBy: [p.id: "claude"], content: [p.id: "x"])
        let events = PlanReadyDetector.events(before: [:], after: after, plans: [p], now: now, timeZone: tz)
        #expect(events.map(\.title) == ["Tomorrow: Rest day"])
        // A kind this build doesn't know is never announced.
        let unknown = plan(nil, date: "2026-10-06")
        let afterUnknown = PlanReadyDetector.snapshot(of: [unknown], updatedAt: [:], createdBy: [unknown.id: "claude"])
        #expect(PlanReadyDetector.events(before: [:], after: afterUnknown, plans: [unknown], now: now, timeZone: tz).isEmpty)
    }

    @Test func aPlannedWorkoutCarriesItsKindIntoTheReminderPlan() {
        let run = PlannedWorkout(date: "2026-10-05", name: "Easy", docData: (try? JSONEncoder().encode(easy)) ?? Data(), kind: .run)
        let reminder = run.reminderPlan(profileName: nil, units: .imperial)
        #expect(reminder.kind == .run)
        #expect(reminder.run == easy)
        #expect(reminder.units == .imperial)
        #expect(reminder.exerciseCount == 0)
        let rest = PlannedWorkout(date: "2026-10-05", name: "Rest", docData: Data(#"{"v":1,"note":" Walk "}"#.utf8), kind: .rest)
        #expect(rest.reminderPlan(profileName: nil).restNote == "Walk")
        #expect(rest.reminderPlan(profileName: nil).headline == "Rest day")
    }
}
