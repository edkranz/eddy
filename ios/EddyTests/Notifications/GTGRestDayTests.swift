import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// GTG and the new plan kinds (rest-and-run spec §5): runs hold nothing; with `gtg.pause_on_rest_days` on, a rest day
/// has no prompts, snoozes or GTG day Live Activity, and logging stays available.
@MainActor
@Suite struct GTGRestDayTests {
    let tz = GTGTestSupport.sydney
    /// Fri 2 Oct 2026, 10:30 AEST.
    let now = GTGTestSupport.utc("2026-10-02T00:30:00Z")
    /// Fri 2 Oct 2026, 08:30 AEST: before the first prompt, so none is due yet (spec §4 D).
    let early = GTGTestSupport.utc("2026-10-01T22:30:00Z")

    func setUp(pauseOnRestDays: Bool?, restOn date: String? = "2026-10-02", restStatus: PlannedWorkoutStatus = .planned)
        throws -> ModelContext {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                  weekdays: [1, 2, 3, 4, 5, 6, 7]))
        let settings = UserSettings(id: UUID())
        settings.timezone = tz.identifier
        if let pauseOnRestDays {
            var prefs = NotificationPrefs()
            prefs.gtgPauseOnRestDays = pauseOnRestDays
            settings.notifications = prefs.merged(into: Data())
        }
        context.insert(settings)
        if let date {
            context.insert(PlannedWorkout(date: date, name: "Rest", status: restStatus,
                                          docData: Data(#"{"v":1,"note":"Walk"}"#.utf8), kind: .rest))
        }
        try context.save()
        return context
    }

    func promptDates(_ center: FakeGTGCenter) -> [Date] {
        center.gtgIDs.compactMap { Double($0.dropFirst(4)) }.map { Date(timeIntervalSince1970: $0) }.sorted()
    }

    @Test func theSettingIsOffByDefault() throws {
        #expect(NotificationPrefs().gtgPauseOnRestDays == false)
        #expect(NotificationPrefs(json: Data("{}".utf8)).gtgPauseOnRestDays == false)
        let input = try GTGScheduleInput.load(from: try setUp(pauseOnRestDays: nil), now: early)
        #expect(input.restDates == ["2026-10-02"])
        #expect(!input.pausesForRest(on: "2026-10-02"))
        #expect(input.today(now: early).nextPrompt == GTGTestSupport.utc("2026-10-01T23:00:00Z"))   // 09:00, as before
    }

    /// Synced like the other prefs: `gtg.pause_on_rest_days`, with keys a newer build wrote kept.
    @Test func theSettingRoundTripsAndKeepsUnknownKeys() throws {
        let raw = Data(#"{"gtg":{"pause_on_rest_days":true,"future_key":7},"future_section":{"a":1}}"#.utf8)
        var prefs = NotificationPrefs(json: raw)
        #expect(prefs.gtgPauseOnRestDays)
        prefs.gtgPauseOnRestDays = false
        let merged = try #require(try JSONDecoder().decode(JSONValue.self, from: prefs.merged(into: raw)).objectValue)
        let gtg = try #require(merged["gtg"]?.objectValue)
        #expect(gtg["pause_on_rest_days"] == .bool(false))
        #expect(gtg["future_key"] == .number(7))
        #expect(merged["future_section"] != nil)
        #expect(NotificationPrefs(json: prefs.merged(into: raw)).gtgPauseOnRestDays == false)
    }

    @Test func offPromptsContinueOnARestDay() async throws {
        let context = try setUp(pauseOnRestDays: false)
        let center = FakeGTGCenter()
        await GTGNotificationService(container: context.container, center: center).reschedule(now: early)
        #expect(promptDates(center).first == GTGTestSupport.utc("2026-10-01T23:00:00Z"))
    }

    @Test func onTheRestDaysPromptsAreDroppedAndTheNextDaysKept() async throws {
        let context = try setUp(pauseOnRestDays: true)
        let center = FakeGTGCenter()
        await GTGNotificationService(container: context.container, center: center).reschedule(now: now)
        let dates = promptDates(center)
        // None on Friday; Saturday starts at 09:00 AEST as usual.
        #expect(dates.first == GTGTestSupport.utc("2026-10-02T23:00:00Z"))
        #expect(!dates.isEmpty)
        let input = try GTGScheduleInput.load(from: context, now: now)
        #expect(input.pausesForRest(on: "2026-10-02"))
        #expect(input.today(now: now).nextPrompt == nil)   // the Today card shows no countdown
        #expect(GTGTodayLookups.compute(input: input, now: now, programIds: Set(input.programs.map(\.id)), perProgram: false).restDay)
    }

    @Test func aSkippedRestPlanPausesNothing() throws {
        let input = try GTGScheduleInput.load(from: try setUp(pauseOnRestDays: true, restStatus: .skipped), now: early)
        #expect(input.restDates.isEmpty)
        #expect(input.today(now: early).nextPrompt != nil)
    }

    @Test func snoozesOnARestDayAreNotScheduled() async throws {
        let context = try setUp(pauseOnRestDays: true)
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        let program = try #require(try context.fetch(FetchDescriptor<GTGProgram>()).first)
        let item = GTGPromptProgram(programId: program.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)
        await service.snooze([item], promptAt: now, now: now)
        #expect(!center.pending.contains { $0.identifier.hasPrefix(NotificationIdentifiers.gtgSnooze) })

        // The same snooze on an ordinary day is scheduled.
        let plain = try setUp(pauseOnRestDays: true, restOn: nil)
        let plainCenter = FakeGTGCenter()
        let plainProgram = try #require(try plain.fetch(FetchDescriptor<GTGProgram>()).first)
        await GTGNotificationService(container: plain.container, center: plainCenter).snooze(
            [GTGPromptProgram(programId: plainProgram.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)],
            promptAt: now, now: now)
        #expect(plainCenter.pending.contains { $0.identifier.hasPrefix(NotificationIdentifiers.gtgSnooze) })
    }

    @Test func theGTGDayActivityDoesNotRunOnAPausedRestDay() async throws {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = GTGDayActivityController()
        controller.isEnabled = { true }
        controller.client = fake.client
        var input = try GTGScheduleInput.load(from: try setUp(pauseOnRestDays: true), now: now)
        controller.refresh(input: input, now: now, canStart: true, allowed: true)
        await controller.settled()
        #expect(controller.activityId == nil)

        // Off: it starts as usual; switching it on mid-day ends it.
        input.prefs.gtgPauseOnRestDays = false
        controller.refresh(input: input, now: now, canStart: true, allowed: true)
        let started = try #require(controller.activityId)
        input.prefs.gtgPauseOnRestDays = true
        controller.refresh(input: input, now: now, canStart: false, allowed: true)
        await controller.settled()
        #expect(controller.activityId == nil)
        #expect(fake.ended.contains(started))
    }

    /// Runs train no GTG muscles: a timed run holds no prompts, unlike a strength session at the same time.
    @Test func runsCreateNoHolds() throws {
        let context = try setUp(pauseOnRestDays: false, restOn: nil)
        let run = PlannedWorkout(date: "2026-10-02", name: "Easy run",
                                 docData: Data(#"{"v":1,"type":"easy","distance_km":8}"#.utf8), kind: .run)
        run.startTime = "13:00"
        context.insert(run)
        try context.save()
        #expect(run.holdPlan == nil)
        #expect(try GTGScheduleInput.load(from: context, now: now).holdPlans.isEmpty)
    }
}
