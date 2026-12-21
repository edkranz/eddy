import Foundation
import Testing
@testable import Eddy

/// "What to do now" and what the tick does, for each state of the workout and GTG Live Activities.
@Suite struct LiveActivityNowTests {
    func state(_ phase: WorkoutActivityAttributes.ContentState.Phase, nextSetId: String? = "set-3",
               setLabel: String = "Set 3/4", restEndsAt: Date? = nil, restRemainingS: Int? = nil,
               completed: Int = 6, startsExercise: Bool? = false) -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: phase, exerciseName: "Pull-up", setLabel: setLabel, target: "8 reps @ RIR 2", previous: "Last: BW × 8",
            nextUp: "Next: Row · 60 kg × 8", nextSetId: nextSetId, restEndsAt: restEndsAt, restRemainingS: restRemainingS,
            restTotalS: restEndsAt == nil && restRemainingS == nil ? nil : 120, completedSets: completed, totalSets: 12,
            restAdjustS: 15, summary: phase == .finished ? "52 min · 12 sets" : nil, startsExercise: startsExercise)
    }

    @Test func aSetIsNextTheTickLogsItAndSkipIsSecondary() {
        let now = WorkoutActivityNow.make(state(.ready), isStale: false)
        #expect(now.kind == .set)
        #expect(now.eyebrow == "SET 3/4")
        #expect(now.title == "Pull-up")
        #expect(now.detail == "8 reps @ RIR 2")
        #expect(now.footnote == "Last: BW × 8")
        #expect(now.compact == "3/4")
        #expect(now.tick == .completeSet(setId: "set-3"))
        #expect(now.tickLabel == "Done set")
        #expect(now.secondary == [.skipSet(setId: "set-3")])
    }

    @Test func warmUpsAndNewExercisesSaySo() {
        #expect(WorkoutActivityNow.make(state(.ready, setLabel: "Warm-up 1/2"), isStale: false).eyebrow == "WARM-UP 1/2")
        #expect(WorkoutActivityNow.make(state(.ready, setLabel: "Warm-up 1/2"), isStale: false).compact == "W1/2")
        #expect(WorkoutActivityNow.make(state(.ready, setLabel: "Set 1/3", startsExercise: true), isStale: false).eyebrow
                == "NEXT EXERCISE · SET 1/3")
        // The very first set of the workout is not "next exercise".
        #expect(WorkoutActivityNow.make(state(.ready, setLabel: "Set 1/3", completed: 0, startsExercise: true), isStale: false)
                    .eyebrow == "SET 1/3")
        #expect(WorkoutActivityNow.compactLabel("Set 2/3 · Left") == "2/3 L")
    }

    @Test func restingTheTickEndsTheRestAndAddAndPauseAreSecondary() {
        let end = t0.addingTimeInterval(90)
        let now = WorkoutActivityNow.make(state(.resting, restEndsAt: end), isStale: false, now: t0)
        #expect(now.kind == .rest)
        #expect(now.restEndsAt == end)
        #expect(now.detail == "Next: Pull-up · Set 3/4 · 8 reps @ RIR 2")
        #expect(now.tick == .endRest(nextSetId: "set-3", restEndsAt: end))
        #expect(now.tickLabel == "End rest")
        #expect(now.secondary == [.addRest(seconds: 15), .pauseRest])
    }

    @Test func pausedRestTheTickStillEndsItAndResumeIsSecondary() {
        let now = WorkoutActivityNow.make(state(.restPaused, restRemainingS: 102), isStale: false)
        #expect(now.kind == .restPaused)
        #expect(now.restRemainingS == 102)
        #expect(now.compact == "1:42")
        #expect(now.tick == .endRest(nextSetId: "set-3", restEndsAt: nil))
        #expect(now.secondary == [.resumeRest])
    }

    /// The rest ran out while the app was asleep: the stale activity says Go, and the tick logs the next set.
    @Test func restOverTheTickLogsTheNextSet() {
        let now = WorkoutActivityNow.make(state(.resting, restEndsAt: t0), isStale: true)
        #expect(now.kind == .go)
        #expect(now.eyebrow == "GO · SET 3/4")
        #expect(now.tick == .completeSet(setId: "set-3"))
    }

    /// Bug (13 Oct): a superset's rest hit 0:00 on the lock screen and stayed there instead of moving on to the next
    /// set. Go waited for iOS to mark the activity stale at the rest's end, and iOS does that well after it (about
    /// 1.5 min on the iOS 26 simulator), while the app, asleep, cannot update it. A render past the end shows Go
    /// without waiting for the flag, like the GTG activity's "due".
    @Test func aRestPastItsEndShowsGoWithoutWaitingForIOSToMarkItStale() {
        let s = state(.resting, restEndsAt: t0)
        #expect(WorkoutActivityNow.make(s, isStale: false, now: t0.addingTimeInterval(-1)).kind == .rest)
        let go = WorkoutActivityNow.make(s, isStale: false, now: t0)
        #expect(go.kind == .go)
        #expect(go.eyebrow == "GO · SET 3/4")
        #expect(go.tick == .completeSet(setId: "set-3"))
        // The flag and the content agree on when that is.
        #expect(WorkoutActivityNow.staleDate(of: s) == t0)
    }

    @Test func everySetTickedHasNoTickAndFinishedShowsTheSummary() {
        let allDone = WorkoutActivityNow.make(state(.ready, nextSetId: nil, setLabel: "All sets done"), isStale: false)
        #expect(allDone.kind == .allDone)
        #expect(allDone.tick == nil)
        #expect(allDone.secondary.isEmpty)
        let finished = WorkoutActivityNow.make(state(.finished), isStale: false)
        #expect(finished.kind == .finished)
        #expect(finished.title == "Workout done")
        #expect(finished.detail == "52 min · 12 sets")
        #expect(finished.tick == nil)
    }

    // MARK: Holds

    func holdState(_ phase: WorkoutActivityAttributes.ContentState.Phase, endsAt: Date?) -> WorkoutActivityAttributes.ContentState {
        var s = state(phase, setLabel: "Set 1/2 · Left")
        s.target = "Hold 30s"
        s.holdSetId = "set-hold"
        s.holdStartedAt = t0
        s.holdEndsAt = endsAt
        return s
    }

    @Test func holdingTheClockCountsTheHoldDownAndTheTickStopsIt() {
        let end = t0.addingTimeInterval(30)
        let now = WorkoutActivityNow.make(holdState(.holding, endsAt: end), isStale: false, now: t0)
        #expect(now.kind == .hold)
        #expect(now.eyebrow == "HOLD · SET 1/2 · LEFT")
        #expect(now.title == "Pull-up")
        #expect(now.detail == "Pull-up · Hold 30s")
        #expect(now.holdEndsAt == end)
        #expect(now.holdStartedAt == t0)
        #expect(now.compact == "")
        #expect(now.tick == .stopHold(setId: "set-hold", switching: false))
        #expect(now.tickLabel == "Stop hold")
        #expect(now.secondary.isEmpty)
    }

    @Test func aHoldWithoutATargetCountsUp() {
        let now = WorkoutActivityNow.make(holdState(.holding, endsAt: nil), isStale: false)
        #expect(now.kind == .hold)
        #expect(now.holdEndsAt == nil)
        #expect(now.holdStartedAt == t0)
    }

    /// Switching, the clock is the right side's: it stands at its full time until the switch ends, then counts down,
    /// with no update from the app (which may be asleep). The tick says it was tapped while switching.
    @Test func switchingSidesShowsTheOtherSidesCountdown() {
        var s = holdState(.switchingSides, endsAt: t0.addingTimeInterval(35))
        s.setLabel = "Set 1/2 · Right"
        s.holdNextEndsAt = t0.addingTimeInterval(65)
        let now = WorkoutActivityNow.make(s, isStale: false, now: t0)
        #expect(now.kind == .switchSides)
        #expect(now.eyebrow == "SWITCH SIDES · SET 1/2 · RIGHT")
        #expect(now.detail == "Pull-up · Hold 30s")
        #expect(now.holdStartedAt == t0.addingTimeInterval(35))
        #expect(now.holdEndsAt == t0.addingTimeInterval(65))
        #expect(now.tick == .stopHold(setId: "set-hold", switching: true))
    }

    /// Getting ready, the clock is the first side's, as while switching: still until the countdown ends, then counting
    /// down unaided. The tick, tapped in the countdown, ends the hold without logging it.
    @Test func theCountdownShowsGetReady() {
        var s = holdState(.gettingReady, endsAt: t0.addingTimeInterval(5))
        s.holdStartedAt = nil
        s.holdNextEndsAt = t0.addingTimeInterval(35)
        let now = WorkoutActivityNow.make(s, isStale: false, now: t0)
        #expect(now.kind == .getReady)
        #expect(now.eyebrow == "GET READY · SET 1/2 · LEFT")
        #expect(now.detail == "Pull-up · Hold 30s")
        #expect(now.holdStartedAt == t0.addingTimeInterval(5))
        #expect(now.holdEndsAt == t0.addingTimeInterval(35))
        #expect(now.isHold && now.waitsForSide)
        #expect(now.tick == .stopHold(setId: "set-hold", switching: true))
        #expect(WorkoutActivityNow.make(s, isStale: true).kind == .holdOver)
    }

    /// The hold ran out while the app was asleep: no countdown; the tick wakes the app, which logs it.
    @Test func aHoldThatRanOutWhileTheAppSleptSaysSo() {
        let now = WorkoutActivityNow.make(holdState(.holding, endsAt: t0), isStale: true)
        #expect(now.kind == .holdOver)
        #expect(now.eyebrow == "TIME · SET 1/2 · LEFT")
        #expect(now.holdEndsAt == nil)
        #expect(now.tick == .stopHold(setId: "set-hold", switching: false))
    }

    /// Like a rest: a render past the hold's end (or, switching sides, past the next side's) says TIME without
    /// waiting for iOS to mark the activity stale.
    @Test func aHoldPastItsEndSaysTimeWithoutWaitingForIOSToMarkItStale() {
        #expect(WorkoutActivityNow.make(holdState(.holding, endsAt: t0), isStale: false, now: t0).kind == .holdOver)
        var switching = holdState(.switchingSides, endsAt: t0)
        switching.holdNextEndsAt = t0.addingTimeInterval(30)
        #expect(WorkoutActivityNow.make(switching, isStale: false, now: t0.addingTimeInterval(1)).kind == .switchSides)
        #expect(WorkoutActivityNow.make(switching, isStale: false, now: t0.addingTimeInterval(30)).kind == .holdOver)
        // Counting up, a hold has no end.
        #expect(WorkoutActivityNow.make(holdState(.holding, endsAt: nil), isStale: false, now: .distantFuture).kind == .hold)
    }

    // MARK: GTG day

    func program(_ id: String, sets: Int, reps: Int, target: Int?) -> GTGDayAttributes.Program {
        GTGDayAttributes.Program(id: id, name: id == "a" ? "Pull-ups" : "Push-ups", repsPerSet: 5, setsToday: sets,
                                 repsToday: reps, targetSets: target)
    }

    @Test func gtgRowsShowProgressAgainstTodaysPromptsAndATick() {
        let next = t0.addingTimeInterval(1_500)
        let state = GTGDayAttributes.ContentState(programs: [program("a", sets: 4, reps: 20, target: 9),
                                                             program("b", sets: 1, reps: 1, target: nil)],
                                                  nextPromptAt: next, heldUntil: nil, holdReason: nil, finishedSummary: nil)
        let now = GTGDayActivityNow.make(state, isStale: false, now: t0)
        #expect(now.rows.map(\.progress) == ["4/9 sets · 20 reps", "1 set · 1 rep"])
        #expect(now.rows.map(\.tickLabel) == ["+5", "+5"])
        #expect(now.status == .next(next))
        #expect(now.countdownTo == next)
        #expect(now.showsTicks)
        // Past the prompt time (the activity went stale) it is due.
        #expect(GTGDayActivityNow.make(state, isStale: true, now: t0).status == .due)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: next).status == .due)
        // A due prompt keeps a timer: it counts up from when it came due.
        #expect(GTGDayActivityNow.make(state, isStale: true, now: t0).dueSince == t0)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: next.addingTimeInterval(300)).dueSince == next)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: t0).dueSince == nil)
    }

    @Test func gtgHeldAndFinishedStates() {
        let until = t0.addingTimeInterval(3_600)
        var state = GTGDayAttributes.ContentState(programs: [program("a", sets: 2, reps: 10, target: 9)],
                                                  nextPromptAt: until.addingTimeInterval(600), heldUntil: until,
                                                  holdReason: "Pull day at 17:30", finishedSummary: nil)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: t0).status == .held(until: until, reason: "Pull day at 17:30"))
        // A hold has a timer too, counting down to its end.
        #expect(GTGDayActivityNow.make(state, isStale: false, now: t0).countdownTo == until)
        // The hold ended (stale at its end): count down to the prompt after it.
        #expect(GTGDayActivityNow.make(state, isStale: true, now: until).status == .next(until.addingTimeInterval(600)))
        state.finish(targetMet: true)
        let finished = GTGDayActivityNow.make(state, isStale: false, now: t0)
        #expect(finished.status == .finished("Done for today · 2 sets · 10 reps"))
        #expect(!finished.showsTicks)
        // Out of prompts short of the target: no tick, and not "done".
        state.finish(targetMet: false)
        let short = GTGDayActivityNow.make(state, isStale: false, now: t0)
        #expect(short.status == .outOfPrompts("Done for today · 2 of 9 planned · 10 reps"))
        #expect(!short.showsTicks)
        // A state from before `targetMet`: read as done, as it was.
        state.targetMet = nil
        #expect(GTGDayActivityNow.make(state, isStale: false, now: t0).status == .finished("Done for today · 2 of 9 planned · 10 reps"))
    }

    /// Spec §4 D: a due prompt stays "Due" until an answer arrives; a refresh never turns it back into a countdown.
    @Test func gtgADuePromptStaysDue() {
        var a = program("a", sets: 0, reps: 0, target: 9)
        a.stillFit = 7
        var state = GTGDayAttributes.ContentState(programs: [a], nextPromptAt: nil, heldUntil: nil, holdReason: nil,
                                                  finishedSummary: nil, dueSince: t0.addingTimeInterval(-5_400))
        let now = GTGDayActivityNow.make(state, isStale: false, now: t0)
        #expect(now.status == .due)
        #expect(now.dueSince == t0.addingTimeInterval(-5_400))
        #expect(now.rows.map(\.progress) == ["0 done · 7 more fit · 9 planned · 0 reps"])
        #expect(now.showsTicks)
        state.heldUntil = t0.addingTimeInterval(3_600)
        #expect(GTGDayActivityNow.make(state, isStale: false, now: t0).status == .held(until: t0.addingTimeInterval(3_600), reason: nil))
    }
}
