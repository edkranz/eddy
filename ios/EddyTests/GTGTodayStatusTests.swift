import Foundation
import Testing
@testable import Eddy

/// "Do all my sets and the GTG timer counts down 16 hours to tomorrow": every GTG surface counts down to today's
/// prompts only and calls the day done once its target is in or its window is over (`GTGStats.today`). "Done for today"
/// at 3 of 5 sets: a day over short of its target is not called done, only out of prompts (`targetMet`).
@Suite struct GTGTodayStatusTests {
    let tz = GTGTestSupport.sydney
    let id = UUID()
    /// Fri 2026-10-02 in Sydney is AEST (+10); DST starts on Sun 4 Oct.
    let fridayTenThirty = GTGTestSupport.utc("2026-10-02T00:30:00Z")
    /// Sat 2026-10-03 09:00 AEST: Friday's program's next day.
    let saturdayNine = GTGTestSupport.utc("2026-10-02T23:00:00Z")

    func program(_ mode: GTGScheduleMode = .rest, weekdays: Set<Int> = Set(1...7), id: UUID? = nil,
                 intervalMin: Int = 60) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id ?? self.id, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                           windowStart: "09:00", windowEnd: "17:00", intervalMin: intervalMin, weekdays: weekdays,
                           scheduleMode: mode)
    }

    /// Sets at Friday 09:00, 09:10, 09:20 … (local), all done.
    func sets(_ count: Int, programId: UUID? = nil) -> [GTGSetSnapshot] {
        (0..<count).map { i in
            GTGSetSnapshot(programId: programId ?? id, reps: 5, status: .done,
                           at: GTGTestSupport.utc("2026-10-01T23:00:00Z").addingTimeInterval(Double(i) * 600))
        }
    }

    func today(_ programs: [GTGProgramSnapshot], now: Date, sets: [GTGSetSnapshot] = [], timeZone: TimeZone? = nil,
               holds: [UUID: [DateInterval]] = [:], suppressUntil: Date? = nil) -> GTGTodayStatus {
        GTGStats.today(for: programs, now: now, timeZone: timeZone ?? tz, holds: holds, suppressUntil: suppressUntil, sets: sets)
    }

    @Test func beforeTodaysFirstPromptTheCountdownShows() {
        let sevenAM = GTGTestSupport.utc("2026-10-01T21:00:00Z")
        let status = today([program()], now: sevenAM)
        #expect(status.nextPrompt == GTGTestSupport.utc("2026-10-01T23:00:00Z"))   // 09:00 today
        #expect(!status.isDone)
    }

    @Test func midWindowAnUnansweredPromptIsDue() {
        let status = today([program()], now: fridayTenThirty, sets: sets(2))   // 09:00, 09:10
        // Spec §4 D: rest's 10:10 prompt has passed unanswered, so it is due; no countdown to 11:10 starts.
        #expect(status.dueSince == GTGTestSupport.utc("2026-10-02T00:10:00Z"))
        #expect(status.nextPrompt == nil)
        #expect(!status.isDone)
    }

    /// Spec §4 D: a due prompt holds until a set or a skip answers it, and then the next counts down as before.
    @Test func aDuePromptHoldsUntilAnswered() {
        let status = today([program()], now: fridayTenThirty)
        #expect(status.dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))   // 09:00
        #expect(status.nextPrompt == nil)
        #expect(!status.isDone)
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-02T01:59:00Z")).dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))
        let set = GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-02T02:00:00Z"))
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-02T02:01:00Z"), sets: [set])
                == GTGTodayStatus(nextPrompt: GTGTestSupport.utc("2026-10-02T03:00:00Z"), isDone: false))
    }

    /// Spec §4 D: a due prompt still closes with the window, and the day is then over.
    @Test func aDuePromptClosesWithTheWindow() {
        let set = GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-02T05:00:00Z"))   // 15:00
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-02T06:30:00Z"), sets: [set])
                == GTGTodayStatus(nextPrompt: nil, dueSince: GTGTestSupport.utc("2026-10-02T06:00:00Z"), isDone: false))
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-02T07:01:00Z"), sets: [set])
                == GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: false))
    }

    /// Final review: a prompt that fell inside a workout that has since ended was never sent, so it is never due, and
    /// the next prompt still counts down (before the fix, 10:05 turned "due" and GTG went quiet for the day).
    @Test func aPromptDuringAFinishedWorkoutIsNeverDue() {
        let set = GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-01T23:05:00Z"))   // 09:05
        let workout = DateInterval(start: GTGTestSupport.utc("2026-10-02T00:00:00Z"), end: GTGTestSupport.utc("2026-10-02T01:00:00Z"))
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: [set],
                                     recentWorkouts: [workout])
        #expect(input.today(now: GTGTestSupport.utc("2026-10-02T01:01:00Z"))
                == GTGTodayStatus(nextPrompt: GTGTestSupport.utc("2026-10-02T01:05:00Z"), isDone: false))   // 11:05
    }

    /// Final review: a hold that has ended (its session done) still made the prompts inside it unsent.
    @Test func aPromptInsideAnEndedHoldIsNeverDue() {
        let plan = GTGHoldPlan(id: UUID(), name: "Pull day", date: "2026-10-02", startTime: "12:00", mainExerciseIds: ["pullups"],
                               fatigueExerciseIds: [])
        // Held 08:00–14:00 (4 h before, 2 h after). The plan is done, so it holds nothing ahead.
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil,
                                     primaryMuscles: ["pullups": ["lats"]], pastHoldPlans: [plan])
        #expect(input.today(now: GTGTestSupport.utc("2026-10-02T04:30:00Z")).dueSince == GTGTestSupport.utc("2026-10-02T04:00:00Z"))   // 14:00
    }

    /// Spec §4 D: a prompt inside a hold was never sent, so it is never due; the first one after the hold is.
    @Test func aPromptInsideAHoldIsNeverDue() {
        let hold = DateInterval(start: GTGTestSupport.utc("2026-10-01T22:30:00Z"), end: GTGTestSupport.utc("2026-10-01T23:30:00Z"))
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-01T23:45:00Z"), holds: [id: [hold]])
                == GTGTodayStatus(nextPrompt: GTGTestSupport.utc("2026-10-02T00:00:00Z"), isDone: false))
        #expect(today([program()], now: GTGTestSupport.utc("2026-10-02T00:15:00Z"), holds: [id: [hold]]).dueSince
                == GTGTestSupport.utc("2026-10-02T00:00:00Z"))
    }

    @Test(arguments: [GTGScheduleMode.rest, .fitWindow])
    func theTargetReachedMidWindowEndsTheDay(_ mode: GTGScheduleMode) {
        // 9 of 9 sets by 10:20: no countdown, and nothing scheduled for the rest of today (rest used to go on to 16:20).
        let status = today([program(mode)], now: fridayTenThirty, sets: sets(9))
        #expect(status == GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: true))
        // The schedule itself: the next prompt that would be sent is tomorrow's first, never one later today.
        #expect(GTGStats.nextPrompt(for: [program(mode)], now: fridayTenThirty, timeZone: tz, sets: sets(9)) == saturdayNine)
        #expect(NotificationScheduler.prompts(for: [program(mode)], from: fridayTenThirty, timeZone: tz, sets: sets(9))
            .allSatisfy { $0.fireDate >= saturdayNine })
    }

    @Test func untickingTheLastSetBringsTheCountdownBack() {
        #expect(today([program()], now: fridayTenThirty, sets: sets(9)).isDone)
        // The 10:20 set deleted (or unticked): 8 of 9, the rest-based prompt one interval after 10:10.
        let status = today([program()], now: fridayTenThirty, sets: Array(sets(9).dropLast()))
        #expect(status == GTGTodayStatus(nextPrompt: GTGTestSupport.utc("2026-10-02T01:10:00Z"), isDone: false))
        let fit = today([program(.fitWindow)], now: fridayTenThirty, sets: Array(sets(9).dropLast()))
        #expect(fit.nextPrompt.map { $0 > fridayTenThirty && $0 < saturdayNine } == true)
        #expect(!fit.isDone)
    }

    @Test func afterTheWindowNothingCountsDownToTomorrow() {
        let fiveThirty = GTGTestSupport.utc("2026-10-02T07:30:00Z")   // 17:30, 3 of 9 sets
        // Over, but short of the target: no prompt left, not "done".
        #expect(today([program()], now: fiveThirty, sets: sets(3)) == GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: false))
        // The bug: the 8-day lookup's answer was tomorrow's 09:00, 15 h 30 min away.
        #expect(GTGStats.nextPrompt(for: [program()], now: fiveThirty, timeZone: tz, sets: sets(3)) == saturdayNine)
    }

    @Test func aLastSetTooLateForAnotherPromptEndsTheDay() {
        // Rest-based, a set at 16:30: the next would be 17:30, after the window. 1 of 9 sets, but no prompt is left.
        let set = GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-02T06:30:00Z"))
        let status = today([program()], now: GTGTestSupport.utc("2026-10-02T06:31:00Z"), sets: [set])
        #expect(status == GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: false))
    }

    @Test func aDayTheProgramDoesNotRunHasNoCountdownAndIsNotDone() {
        let monToThu = program(weekdays: [1, 2, 3, 4])   // Friday off
        #expect(today([monToThu], now: fridayTenThirty) == GTGTodayStatus(nextPrompt: nil, isDone: false))
        #expect(GTGStats.nextPrompt(for: [monToThu], now: fridayTenThirty, timeZone: tz) != nil)   // Monday's
        #expect(today([], now: fridayTenThirty) == GTGTodayStatus())
    }

    @Test func oneProgramDoneAnotherStillGoing() {
        let other = program(id: UUID(), intervalMin: 120)   // 09:00, 11:00 … 17:00, nothing logged
        let status = today([program(), other], now: fridayTenThirty, sets: sets(9))
        // The other's 09:00 prompt is still unanswered: due, so no countdown.
        #expect(status == GTGTodayStatus(nextPrompt: nil, dueSince: GTGTestSupport.utc("2026-10-01T23:00:00Z"), isDone: false))
        // After both windows: the first met its target, the second did not, so the day is over but not done.
        let evening = GTGTestSupport.utc("2026-10-02T07:30:00Z")
        #expect(today([program(), other], now: evening, sets: sets(9)) == GTGTodayStatus(nextPrompt: nil, isDone: true,
                                                                                        targetMet: false))
    }

    @Test func aHoldOrAWorkoutToTheEndOfTheDayIsNoCountdownButNotDone() {
        let rest = DateInterval(start: fridayTenThirty, end: GTGTestSupport.utc("2026-10-02T09:30:00Z"))   // to 19:30
        // The hold starts at 10:30, after the 09:00 prompt was sent: that one is still due.
        #expect(today([program()], now: fridayTenThirty, holds: [id: [rest]])
                == GTGTodayStatus(nextPrompt: nil, dueSince: GTGTestSupport.utc("2026-10-01T23:00:00Z"), isDone: false))
        let midnight = GTGTestSupport.utc("2026-10-02T14:00:00Z")
        #expect(today([program()], now: fridayTenThirty, suppressUntil: midnight) == GTGTodayStatus(nextPrompt: nil, isDone: false))
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: fridayTenThirty)
        #expect(input.today(now: fridayTenThirty) == GTGTodayStatus(nextPrompt: nil, isDone: false))
    }

    /// "Today" is the settings time zone's day, midnight to midnight, DST days included.
    @Test func todayFollowsTheSettingsTimeZoneAcrossDST() {
        // Sun 4 Oct (Sydney springs forward at 02:00), 17:30 AEDT: Monday's 09:00 falls on the same UTC date, still
        // not today.
        let sundayEvening = GTGTestSupport.utc("2026-10-04T06:30:00Z")
        let monday = GTGTestSupport.utc("2026-10-04T22:00:00Z")
        #expect(GTGStats.nextPrompt(for: [program()], now: sundayEvening, timeZone: tz) == monday)
        #expect(today([program()], now: sundayEvening) == GTGTodayStatus(nextPrompt: nil, isDone: true))
        // 01:30 AEST on the same 23-hour day: 09:00 AEDT is today's first prompt.
        let beforeTheJump = GTGTestSupport.utc("2026-10-03T15:30:00Z")
        #expect(today([program()], now: beforeTheJump) == GTGTodayStatus(nextPrompt: GTGTestSupport.utc("2026-10-03T22:00:00Z"),
                                                                           isDone: false))
        // One instant, two settings time zones: 13:00 Friday in Sydney (14:00 next), 23:00 Thursday in New York
        // (window over: done, no countdown to Friday).
        let instant = GTGTestSupport.utc("2026-10-02T03:00:00Z")
        let newYork = TimeZone(identifier: "America/New_York")!
        #expect(today([program()], now: instant).dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))   // 09:00, unanswered
        #expect(today([program()], now: instant, timeZone: newYork) == GTGTodayStatus(nextPrompt: nil, isDone: true))
    }

    @Test func theNextDayCountsDownAsUsual() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(9))
        #expect(input.today(now: fridayTenThirty) == GTGTodayStatus(nextPrompt: nil, isDone: true, targetMet: true))
        let saturdaySeven = GTGTestSupport.utc("2026-10-02T21:00:00Z")
        #expect(input.today(now: saturdaySeven) == GTGTodayStatus(nextPrompt: saturdayNine, isDone: false))
    }

    // MARK: Surfaces

    @MainActor @Test func theTodayCardShowsDoneAndNoCountdown() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(9))
        let done = GTGTodayLookups.compute(input: input, now: fridayTenThirty, programIds: [id], perProgram: true)
        #expect(done.next == nil)
        #expect(done.done)
        #expect(done.targetMet)
        #expect(GTGTodayCard.dayOver(isDone: done.done, done: done.setsDone, planned: done.setsPlanned, programCount: 1) == "Done for today")
        #expect(done.nextByProgram[id] == nil)
        var undone = input
        undone.recentSets = Array(sets(9).dropLast())
        let back = GTGTodayLookups.compute(input: undone, now: fridayTenThirty, programIds: [id], perProgram: true)
        #expect(back.next == GTGTestSupport.utc("2026-10-02T01:10:00Z"))
        #expect(!back.done)
        #expect(GTGTodayCard.dayOver(isDone: back.done, done: back.setsDone, planned: back.setsPlanned, programCount: 1) == nil)
    }

    /// Spec §4 C: once the window closes short of the plan the header says how many were done out of how many planned.
    @MainActor @Test func theTodayCardSaysDoneOutOfPlannedWhenTheWindowClosesShort() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(3))
        let fiveThirty = GTGTestSupport.utc("2026-10-02T07:30:00Z")
        let closed = GTGTodayLookups.compute(input: input, now: fiveThirty, programIds: [id], perProgram: false)
        #expect(closed.next == nil)
        #expect(closed.done)
        #expect(!closed.targetMet)
        #expect(closed.setsDone == 3)
        #expect(closed.setsPlanned == 9)
        #expect(GTGTodayCard.dayOver(isDone: closed.done, done: closed.setsDone, planned: closed.setsPlanned, programCount: 2)
                == "Done for today · 3 of 9 planned")
        // One program: the header stays short and the row says "3 of 9 planned".
        #expect(GTGTodayCard.dayOver(isDone: closed.done, done: closed.setsDone, planned: closed.setsPlanned, programCount: 1)
                == "Done for today")
        #expect(GTGTodayCard.plannedSuffix(isDone: closed.done, done: closed.setsDone, planned: closed.setsPlanned,
                                           programCount: 1) == " · 3 of 9 planned")
        #expect(closed.targets[id] == 9)   // the row still reads "3/9 sets"
    }

    @MainActor @Test func theLiveActivityShowsTheFinishedDayNotTomorrowsCountdown() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(9))
        let state = GTGDayActivityController.state(input: input, now: fridayTenThirty)
        #expect(state.nextPromptAt == nil)
        #expect(state.finishedSummary == "Done for today · 9 sets · 45 reps")
        #expect(state.targetMet == true)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: fridayTenThirty).status
            == .finished("Done for today · 9 sets · 45 reps"))

        var undone = input
        undone.recentSets = Array(sets(9).dropLast())
        let back = GTGDayActivityController.state(input: undone, now: fridayTenThirty)
        #expect(back.finishedSummary == nil)
        #expect(back.nextPromptAt == GTGTestSupport.utc("2026-10-02T01:10:00Z"))
    }

    /// The Live Activity's summary is as honest as the card's: out of prompts at 3 of 9 is not a tick.
    @MainActor @Test func theLiveActivityDoesNotCallAShortDayDone() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(3))
        let state = GTGDayActivityController.state(input: input, now: GTGTestSupport.utc("2026-10-02T07:30:00Z"))
        #expect(state.nextPromptAt == nil)
        #expect(state.finishedSummary == "Done for today · 3 of 9 planned · 15 reps")
        #expect(state.targetMet == false)
        let now = GTGDayActivityNow.make(state, isStale: false)
        #expect(now.status == .outOfPrompts("Done for today · 3 of 9 planned · 15 reps"))
        #expect(!now.showsTicks)
    }

    /// Spec §4 D: the GTG day Live Activity keeps an unanswered prompt "Due" across refreshes, with what still fits.
    @MainActor @Test func theLiveActivityKeepsADuePromptDue() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil)
        for now in [fridayTenThirty, GTGTestSupport.utc("2026-10-02T01:59:00Z")] {
            let state = GTGDayActivityController.state(input: input, now: now)
            #expect(state.dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))
            #expect(state.nextPromptAt == nil)
            #expect(GTGDayActivityNow.make(state, isStale: false, now: now).status == .due)
        }
        #expect(GTGDayActivityController.state(input: input, now: fridayTenThirty).programs[0].stillFit == 7)
    }

    @MainActor @Test func theLiveActivityFinishesMidWindowAndIsNotStartedOnADoneDay() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = GTGDayActivityController()
        controller.isEnabled = { true }
        controller.client = fake.client
        let done = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, recentSets: sets(9))
        controller.refresh(input: done, now: fridayTenThirty, canStart: true, allowed: true)
        #expect(controller.activityId == nil)

        var going = done
        going.recentSets = Array(sets(9).dropLast())
        controller.refresh(input: going, now: fridayTenThirty, canStart: true, allowed: true)
        #expect(controller.activityId != nil)
        controller.refresh(input: done, now: fridayTenThirty, canStart: false, allowed: true)
        await controller.settled()
        #expect(fake.updates.last?.state.finishedSummary == "Done for today · 9 sets · 45 reps")
        #expect(fake.updates.last?.state.nextPromptAt == nil)
        #expect(fake.ended.isEmpty)   // it stays, finished, until the window closes
    }
}
