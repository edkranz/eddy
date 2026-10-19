import Foundation
import Testing
@testable import Eddy

@Suite struct GTGHoldPlannerTests {
    let tz = GTGTestSupport.sydney
    let pullID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D01")!
    let pushID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D02")!
    /// Mon 5 Oct 2026, 08:00 AEDT.
    let now = GTGTestSupport.utc("2026-10-04T21:00:00Z")
    let muscles: [String: Set<String>] = ["pullups": ["lats"], "pushups": ["chest"], "row": ["lats"], "squat": ["quads"]]

    func program(_ id: UUID, _ exercise: String, start: String = "09:00", end: String = "21:00") -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id, exerciseId: exercise, exerciseName: exercise, repsPerSet: 5, windowStart: start,
                           windowEnd: end, intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
    }

    func plan(_ exercises: [String] = ["row"], date: String = "2026-10-05", start: String = "17:30",
              fatigue: Set<String> = []) -> GTGHoldPlan {
        GTGHoldPlan(id: UUID(), name: "Pull day", date: date, startTime: start, mainExerciseIds: exercises,
                    fatigueExerciseIds: fatigue)
    }

    @Test func holdsTheProgramOnTheSameMusclesFromLeadToResume() throws {
        let holds = GTGHoldPlanner.holds(plans: [plan()], programs: [program(pullID, "pullups"), program(pushID, "pushups")],
                                         primaryMuscles: muscles, settings: .init(), now: now, timeZone: tz)
        let hold = try #require(holds.first)
        #expect(holds.count == 1)
        #expect(hold.programId == pullID)
        #expect(hold.muscleIds == ["lats"])
        #expect(hold.interval.start == GTGTestSupport.utc("2026-10-05T02:30:00Z"))   // 13:30 AEDT
        #expect(hold.interval.end == GTGTestSupport.utc("2026-10-05T08:30:00Z"))     // 19:30 AEDT
        #expect(!hold.allDay)
    }

    @Test func leadAndResumeFollowTheSettings() throws {
        let hold = try #require(GTGHoldPlanner.holds(plans: [plan()], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                                     settings: .init(leadHours: 1, resumeAfterHours: 0), now: now, timeZone: tz).first)
        #expect(hold.interval.start == GTGTestSupport.utc("2026-10-05T05:30:00Z"))
        #expect(hold.interval.end == GTGTestSupport.utc("2026-10-05T06:30:00Z"))
    }

    @Test func noOverlapNoHold() {
        #expect(GTGHoldPlanner.holds(plans: [plan(["squat"])], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                     settings: .init(), now: now, timeZone: tz).isEmpty)
    }

    @Test func gtgFatigueHoldsFromTheStartOfTheDayUnlessTurnedOff() throws {
        let flagged = plan(fatigue: ["pullups"])
        let hold = try #require(GTGHoldPlanner.holds(plans: [flagged], programs: [program(pullID, "pullups")],
                                                     primaryMuscles: muscles, settings: .init(), now: now, timeZone: tz).first)
        #expect(hold.allDay)
        #expect(hold.interval.start == GTGTestSupport.utc("2026-10-04T13:00:00Z"))   // 00:00 AEDT
        let off = try #require(GTGHoldPlanner.holds(plans: [flagged], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                                    settings: .init(fatigueHoldsAllDay: false), now: now, timeZone: tz).first)
        #expect(!off.allDay)
        #expect(off.interval.start == GTGTestSupport.utc("2026-10-05T02:30:00Z"))
    }

    @Test @MainActor func untimedPlansNeverHold() throws {
        let context = try makeContext()
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let untimed = PlannedWorkout(date: "2026-10-05", name: "Pull", docData: doc)
        context.insert(untimed)
        #expect(untimed.holdPlan == nil)
        untimed.startTime = "17:30"
        #expect(untimed.holdPlan?.mainExerciseIds == ["row"])
        untimed.statusValue = .started
        #expect(untimed.holdPlan == nil)
    }

    @Test func warmUpOnlyItemsDoNotCount() throws {
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"warmup"}]},{"exercise_id":"squat","sets":[{"type":"normal"}]}]},{"kind":"warmup","items":[{"exercise_id":"pullups","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let p = PlannedWorkout(date: "2026-10-05", name: "Legs", docData: doc)
        p.startTime = "17:30"
        #expect(p.holdPlan?.mainExerciseIds == ["squat"])
    }

    @Test func aLateOrMissedSessionStopsHoldingAfterTheResumeTime() {
        let evening = GTGTestSupport.utc("2026-10-05T09:00:00Z")   // 20:00, after 19:30
        #expect(GTGHoldPlanner.holds(plans: [plan()], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                     settings: .init(), now: evening, timeZone: tz).isEmpty)
    }

    @Test func variantsHoldEachAndOverlappingWindowsMerge() {
        let gym = plan(start: "17:30")
        let home = plan(start: "18:30")
        let holds = GTGHoldPlanner.holds(plans: [gym, home], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                         settings: .init(), now: now, timeZone: tz)
        #expect(holds.count == 2)
        let windows = GTGHoldPlanner.windows(holds)
        #expect(windows[pullID] == [DateInterval(start: GTGTestSupport.utc("2026-10-05T02:30:00Z"),
                                                 end: GTGTestSupport.utc("2026-10-05T09:30:00Z"))])
    }

    @Test func onTheSpringForwardDayTheLeadIsElapsedTime() throws {
        // Sun 4 Oct 2026: 02:00–03:00 does not exist. A 06:00 AEDT session held 4 h before starts at 01:00 AEST.
        let early = plan(date: "2026-10-04", start: "06:00")
        let at = GTGTestSupport.utc("2026-10-03T13:00:00Z")   // 23:00 Sat AEST
        let hold = try #require(GTGHoldPlanner.holds(plans: [early], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                                     settings: .init(), now: at, timeZone: tz).first)
        #expect(hold.startsAt == GTGTestSupport.utc("2026-10-03T19:00:00Z"))
        #expect(hold.interval.start == GTGTestSupport.utc("2026-10-03T15:00:00Z"))
    }

    @Test func mergedPromptsDropOnlyTheHeldProgram() {
        let holds = GTGHoldPlanner.holds(plans: [plan()], programs: [program(pullID, "pullups"), program(pushID, "pushups")],
                                         primaryMuscles: muscles, settings: .init(), now: now, timeZone: tz)
        let prompts = NotificationScheduler.prompts(for: [program(pullID, "pullups"), program(pushID, "pushups")], from: now,
                                                    timeZone: tz, horizon: 14 * 3600, holds: GTGHoldPlanner.windows(holds))
        let at14 = prompts.first { $0.fireDate == GTGTestSupport.utc("2026-10-05T03:00:00Z") }   // 14:00
        #expect(at14?.programIDs == [pushID])
        let at10 = prompts.first { $0.fireDate == GTGTestSupport.utc("2026-10-04T23:00:00Z") }   // 10:00
        #expect(Set(at10?.programIDs ?? []) == [pullID, pushID])
        let at20 = prompts.first { $0.fireDate == GTGTestSupport.utc("2026-10-05T09:00:00Z") }   // 20:00: resumed
        #expect(Set(at20?.programIDs ?? []) == [pullID, pushID])
    }

    @Test func aManualPauseSkipsPromptsUntilItEnds() {
        var paused = program(pullID, "pullups")
        paused.pausedUntil = GTGTestSupport.utc("2026-10-05T03:30:00Z")   // 14:30
        let prompts = NotificationScheduler.prompts(for: [paused], from: now, timeZone: tz, horizon: 14 * 3600)
        #expect(prompts.first?.fireDate == GTGTestSupport.utc("2026-10-05T04:00:00Z"))   // 15:00
    }

    @Test func describesTheHoldForTodayCard() throws {
        let hold = try #require(GTGHoldPlanner.holds(plans: [plan()], programs: [program(pullID, "pullups")], primaryMuscles: muscles,
                                                     settings: .init(), now: now, timeZone: tz).first)
        let text = GTGHoldPlanner.describe(hold, muscleNames: ["lats": "lats"], timeZone: tz)
        #expect(text.hasPrefix("Held "))
        #expect(text.contains("Pull day at "))
        #expect(text.hasSuffix("(same muscles: lats)"))
        let notes = GTGHoldPlanner.noteRequests([hold], muscleNames: ["lats": "lats"], now: now, timeZone: tz, limit: 3)
        #expect(notes.map(\.identifier) == ["gtghold.\(hold.planId.wireString)"])
        #expect(notes.first?.content.interruptionLevel == .passive)
        #expect(GTGHoldPlanner.noteRequests([hold], muscleNames: [:], now: now, timeZone: tz, limit: 0).isEmpty)
    }
}

@Suite struct GTGSnoozeTests {
    let tz = GTGTestSupport.sydney
    let id = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D01")!

    func program(every: Int = 60, end: String = "17:00") -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5, windowStart: "09:00",
                           windowEnd: end, intervalMin: every, weekdays: [1, 2, 3, 4, 5, 6, 7])
    }

    @Test func snoozesWhenNoRegularPromptComesSoon() {
        let now = GTGTestSupport.utc("2026-10-04T23:05:00Z")   // Mon 10:05 AEDT; next prompt 11:00
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: now, snoozeMin: 15, timeZone: tz)
                == now.addingTimeInterval(900))
    }

    @Test func skippedWhenARegularPromptComesWithinSnoozePlusFive() {
        let now = GTGTestSupport.utc("2026-10-04T23:45:00Z")   // 10:45; a set at 10:00, so the next prompt is 11:00
        let set = GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-04T23:00:00Z"))
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: now, snoozeMin: 15, timeZone: tz, sets: [set]) == nil)
    }

    /// Spec §4 D: with nothing logged, the 09:00 prompt is still due; no later prompt is coming, so the snooze fires.
    @Test func aDuePromptsSnoozeIsNotBlockedByTheOnTimeProjection() {
        let now = GTGTestSupport.utc("2026-10-04T23:45:00Z")   // 10:45, nothing logged today
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: now, snoozeMin: 15, timeZone: tz)
                == now.addingTimeInterval(900))
    }

    @Test func skippedInsideAHoldOrPause() {
        let now = GTGTestSupport.utc("2026-10-04T23:05:00Z")
        let hold = [id: [DateInterval(start: now, duration: 3600)]]
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: now, snoozeMin: 15, timeZone: tz, holds: hold) == nil)
        var paused = program()
        paused.pausedUntil = now.addingTimeInterval(7200)
        #expect(NotificationScheduler.snoozeFireDate(for: [paused], now: now, snoozeMin: 15, timeZone: tz) == nil)
    }

    @Test func skippedAfterTheWindowEndPlusHalfTheInterval() {
        let late = GTGTestSupport.utc("2026-10-05T06:20:00Z")    // 17:20; window ended 17:00, +30 min allowed
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: late, snoozeMin: 15, timeZone: tz) == nil)
        let ok = GTGTestSupport.utc("2026-10-05T06:05:00Z")      // 17:05 → 17:20 is inside 17:30
        #expect(NotificationScheduler.snoozeFireDate(for: [program()], now: ok, snoozeMin: 15, timeZone: tz) != nil)
    }
}

@MainActor
@Suite struct GTGSnoozeServiceTests {
    /// Finding: a snooze that couldn't be scheduled (a regular prompt comes soon) still removed the pending one.
    @Test func aSnoozeThatIsNotScheduledKeepsThePendingOne() async throws {
        let context = try GTGTestSupport.container().mainContext
        let settings = UserSettings(id: UUID())
        settings.timezone = "Australia/Sydney"
        context.insert(settings)
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                 intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], now: GTGTestSupport.utc("2026-09-01T00:00:00Z"))
        context.insert(program)
        // A set at 10:00, so the next prompt is 11:00 (with nothing logged, 09:00 would still be due).
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                              at: GTGTestSupport.utc("2026-10-04T23:00:00Z")))
        try context.save()
        let items = [GTGPromptProgram(programId: program.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)]
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        let early = GTGTestSupport.utc("2026-10-04T23:05:00Z")   // Mon 10:05; next prompt 11:00
        await service.snooze(items, promptAt: early, now: early)
        let pending = center.pending.map(\.identifier)
        #expect(pending.count == 1)

        await service.snooze(items, promptAt: early, now: GTGTestSupport.utc("2026-10-04T23:45:00Z"))   // 10:45

        #expect(center.pending.map(\.identifier) == pending)
    }
}
