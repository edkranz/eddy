import Foundation
import SwiftData
import Testing
@testable import Eddy

private let left = UUID()
private let right = UUID()

struct HoldTimerStateTests {
    @Test func aHoldCountsDownAndRecordsItsTargetAtZero() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], now: t0)
        #expect(s.phase == .holding(HoldSegment(setId: left, side: nil, targetSeconds: 30), startedAt: t0, endsAt: t0.addingTimeInterval(30)))
        #expect(s.advance(to: t0.addingTimeInterval(29)).isEmpty)
        let events = s.advance(to: t0.addingTimeInterval(30.4))
        #expect(events == [.recorded(setId: left, seconds: 30, atZero: true, at: t0.addingTimeInterval(30)),
                           .finished(setId: left, at: t0.addingTimeInterval(30))])
        #expect(s == .idle)
    }

    @Test func stoppingEarlyRecordsTheElapsedTime() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], now: t0)
        let events = s.stop(now: t0.addingTimeInterval(21.6))
        #expect(events == [.recorded(setId: left, seconds: 22, atZero: false, at: t0.addingTimeInterval(21.6)),
                           .finished(setId: left, at: t0.addingTimeInterval(21.6))])
        #expect(s == .idle)
    }

    @Test func withoutATargetItCountsUpUntilStop() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: nil)], now: t0)
        #expect(s.advance(to: t0.addingTimeInterval(3_600)).isEmpty)
        #expect(s.nextBoundary == nil)
        #expect(s.stop(now: t0.addingTimeInterval(45)).first == .recorded(setId: left, seconds: 45, atZero: false,
                                                                            at: t0.addingTimeInterval(45)))
    }

    @Test func aSingleSideHoldSwitchesSidesThenTimesTheOtherSide() {
        var s = HoldTimerState.idle
        let l = HoldSegment(setId: left, side: .left, targetSeconds: 30)
        let r = HoldSegment(setId: right, side: .right, targetSeconds: 30)
        s.start([l, r], now: t0)
        #expect(s.nextBoundary == t0.addingTimeInterval(30))
        // Left side over: recorded, then the switch countdown.
        #expect(s.advance(to: t0.addingTimeInterval(30)) == [.recorded(setId: left, seconds: 30, atZero: true, at: t0.addingTimeInterval(30))])
        let switchEnd = t0.addingTimeInterval(30 + HoldTimerState.switchSeconds)
        #expect(s.phase == .switching(to: r, endsAt: switchEnd))
        #expect(s.currentSetId == right)
        // The right side starts by itself when the switch is over.
        #expect(s.advance(to: switchEnd).isEmpty)
        #expect(s.phase == .holding(r, startedAt: switchEnd, endsAt: switchEnd.addingTimeInterval(30)))
        let events = s.advance(to: switchEnd.addingTimeInterval(30))
        #expect(events == [.recorded(setId: right, seconds: 30, atZero: true, at: switchEnd.addingTimeInterval(30)),
                           .finished(setId: right, at: switchEnd.addingTimeInterval(30))])
    }

    /// Back from the background long after: every boundary that passed is caught up in order, at its own time.
    @Test func catchesUpEveryBoundaryAtOnce() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 20),
                 HoldSegment(setId: right, side: .right, targetSeconds: 20)], now: t0)
        let events = s.advance(to: t0.addingTimeInterval(600))
        let rightEnd = t0.addingTimeInterval(40 + HoldTimerState.switchSeconds)
        #expect(events == [.recorded(setId: left, seconds: 20, atZero: true, at: t0.addingTimeInterval(20)),
                           .recorded(setId: right, seconds: 20, atZero: true, at: rightEnd),
                           .finished(setId: right, at: rightEnd)])
        #expect(s == .idle)
    }

    @Test func startNowSkipsTheRestOfTheSwitch() {
        var s = HoldTimerState.idle
        let r = HoldSegment(setId: right, side: .right, targetSeconds: 30)
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30), r], now: t0)
        _ = s.advance(to: t0.addingTimeInterval(31))
        s.startNext(now: t0.addingTimeInterval(32))
        #expect(s.phase == .holding(r, startedAt: t0.addingTimeInterval(32), endsAt: t0.addingTimeInterval(62)))
    }

    @Test func stoppingTheFirstSideEarlyStillTimesTheOtherSide() {
        var s = HoldTimerState.idle
        let r = HoldSegment(setId: right, side: .right, targetSeconds: 30)
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30), r], now: t0)
        #expect(s.stop(now: t0.addingTimeInterval(12)) == [.recorded(setId: left, seconds: 12, atZero: false, at: t0.addingTimeInterval(12))])
        #expect(s.phase == .switching(to: r, endsAt: t0.addingTimeInterval(12 + HoldTimerState.switchSeconds)))
    }

    @Test func cancelRecordsNothingAndOnlyFinishesWhenASideWasRecorded() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], now: t0)
        #expect(s.cancel(now: t0.addingTimeInterval(5)).isEmpty)
        #expect(s == .idle)

        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                 HoldSegment(setId: right, side: .right, targetSeconds: 30)], now: t0)
        _ = s.advance(to: t0.addingTimeInterval(30))
        // The left side is logged: the normal rest follows it.
        #expect(s.cancel(now: t0.addingTimeInterval(31)) == [.finished(setId: left, at: t0.addingTimeInterval(31))])
        #expect(s == .idle)
    }

    /// Review: a 0 s target (a set's or last time's) ended the hold at once and logged 0 s. It counts up instead.
    @Test func aZeroTargetCountsUp() {
        #expect(HoldSegment(setId: left, side: nil, targetSeconds: 0).targetSeconds == nil)
        #expect(HoldSegment(setId: left, side: nil, targetSeconds: -5).targetSeconds == nil)
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 0)], now: t0)
        #expect(s.advance(to: t0.addingTimeInterval(60)).isEmpty)
        #expect(s.isActive)
    }

    /// The rest that follows the hold, for the background "Rest over" alert: after the last side, if it ran untouched.
    @Test func thePlannedRestFollowsTheLastSide() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                 HoldSegment(setId: right, side: .right, targetSeconds: 40)], restAfter: 60, now: t0)
        #expect(s.plannedRestEnd == t0.addingTimeInterval(30 + HoldTimerState.switchSeconds + 40 + 60))
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], restAfter: nil, now: t0)
        #expect(s.plannedRestEnd == nil)
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: nil)], restAfter: 60, now: t0)
        #expect(s.plannedRestEnd == nil)   // counting up: no end to plan from
    }

    /// Saved with the workout so a relaunch takes the hold back.
    @Test func survivesEncoding() throws {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                 HoldSegment(setId: right, side: .right, targetSeconds: 30)], restAfter: 45, now: t0)
        _ = s.advance(to: t0.addingTimeInterval(31))
        let again = try JSONDecoder().decode(HoldTimerState.self, from: JSONEncoder().encode(s))
        #expect(again == s)
    }

    /// The background alerts: the switch at the end of the first side, and the end of the last.
    @Test func plannedAlertsFollowTheTimeline() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                 HoldSegment(setId: right, side: .right, targetSeconds: 40)], now: t0)
        #expect(s.plannedAlerts == [HoldAlert(at: t0.addingTimeInterval(30), kind: .switchSides(.right)),
                                    HoldAlert(at: t0.addingTimeInterval(30 + HoldTimerState.switchSeconds + 40), kind: .done)])
        _ = s.advance(to: t0.addingTimeInterval(31))
        #expect(s.plannedAlerts == [HoldAlert(at: t0.addingTimeInterval(30 + HoldTimerState.switchSeconds + 40), kind: .done)])

        var up = HoldTimerState.idle
        up.start([HoldSegment(setId: left, side: nil, targetSeconds: nil)], now: t0)
        #expect(up.plannedAlerts.isEmpty)
    }

    // MARK: Countdown

    /// Start, then time to get into position: the side's clock starts when the countdown is over.
    @Test func theCountdownComesBeforeTheFirstSide() {
        var s = HoldTimerState.idle
        let l = HoldSegment(setId: left, side: .left, targetSeconds: 30)
        s.start([l], countdown: 5, now: t0)
        #expect(s.phase == .countdown(to: l, endsAt: t0.addingTimeInterval(5), seconds: 5))
        #expect(s.currentSetId == left)
        #expect(s.nextBoundary == t0.addingTimeInterval(5))
        #expect(s.advance(to: t0.addingTimeInterval(4.9)).isEmpty)
        #expect(s.advance(to: t0.addingTimeInterval(5)).isEmpty)
        #expect(s.phase == .holding(l, startedAt: t0.addingTimeInterval(5), endsAt: t0.addingTimeInterval(35)))
        // 0 s: no countdown, the side starts at once.
        s.start([l], countdown: 0, now: t0)
        #expect(s.phase == .holding(l, startedAt: t0, endsAt: t0.addingTimeInterval(30)))
    }

    /// −5 s / +5 s on the running count-in: it moves the end and the length, up to 30 s, and 0 starts the hold.
    @Test func theCountdownCanBeLengthenedAndShortened() {
        var s = HoldTimerState.idle
        let l = HoldSegment(setId: left, side: nil, targetSeconds: 30)
        s.start([l], countdown: 5, now: t0)
        s.adjustCountdown(by: 5, now: t0.addingTimeInterval(1))
        #expect(s.phase == .countdown(to: l, endsAt: t0.addingTimeInterval(10), seconds: 10))
        s.adjustCountdown(by: -5, now: t0.addingTimeInterval(1))
        #expect(s.phase == .countdown(to: l, endsAt: t0.addingTimeInterval(5), seconds: 5))
        // Capped at 30 s in all.
        s.adjustCountdown(by: 100, now: t0.addingTimeInterval(1))
        #expect(s.phase == .countdown(to: l, endsAt: t0.addingTimeInterval(30), seconds: 30))
        // Shortened to nothing (or past it): the hold starts now.
        s.adjustCountdown(by: -100, now: t0.addingTimeInterval(2))
        #expect(s.phase == .holding(l, startedAt: t0.addingTimeInterval(2), endsAt: t0.addingTimeInterval(32)))
        // Outside a count-in it does nothing.
        let before = s
        s.adjustCountdown(by: 5, now: t0.addingTimeInterval(3))
        #expect(s == before)
    }

    /// Back from the background: the countdown, both sides and the switch are caught up in one advance.
    @Test func catchesUpAcrossTheCountdown() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 20),
                 HoldSegment(setId: right, side: .right, targetSeconds: 20)], countdown: 5, now: t0)
        let events = s.advance(to: t0.addingTimeInterval(600))
        let leftEnd = t0.addingTimeInterval(5 + 20)
        let rightEnd = leftEnd.addingTimeInterval(HoldTimerState.switchSeconds + 20)
        #expect(events == [.recorded(setId: left, seconds: 20, atZero: true, at: leftEnd),
                           .recorded(setId: right, seconds: 20, atZero: true, at: rightEnd),
                           .finished(setId: right, at: rightEnd)])
        #expect(s == .idle)
    }

    @Test func stopOrCancelDuringTheCountdownRecordsNothing() {
        var s = HoldTimerState.idle
        let segments = [HoldSegment(setId: left, side: .left, targetSeconds: 30),
                        HoldSegment(setId: right, side: .right, targetSeconds: 30)]
        s.start(segments, countdown: 5, now: t0)
        #expect(s.stop(now: t0.addingTimeInterval(2)).isEmpty)
        #expect(s == .idle)
        s.start(segments, countdown: 5, now: t0)
        #expect(s.cancel(now: t0.addingTimeInterval(2)).isEmpty)
        #expect(s == .idle)
    }

    @Test func startNowSkipsTheRestOfTheCountdown() {
        var s = HoldTimerState.idle
        let l = HoldSegment(setId: left, side: nil, targetSeconds: 30)
        s.start([l], countdown: 10, now: t0)
        s.startNext(now: t0.addingTimeInterval(2))
        #expect(s.phase == .holding(l, startedAt: t0.addingTimeInterval(2), endsAt: t0.addingTimeInterval(32)))
        #expect(s.countdownEndsAt == nil)
    }

    /// The background alerts and the rest after the hold move back by the countdown.
    @Test func plannedAlertsAndRestFollowTheCountdown() {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                 HoldSegment(setId: right, side: .right, targetSeconds: 40)], countdown: 5, restAfter: 60, now: t0)
        let done = t0.addingTimeInterval(5 + 30 + HoldTimerState.switchSeconds + 40)
        #expect(s.plannedAlerts == [HoldAlert(at: t0.addingTimeInterval(35), kind: .switchSides(.right)),
                                    HoldAlert(at: done, kind: .done)])
        #expect(s.plannedRestEnd == done.addingTimeInterval(60))

        var up = HoldTimerState.idle
        up.start([HoldSegment(setId: left, side: nil, targetSeconds: nil)], countdown: 5, now: t0)
        #expect(up.plannedAlerts.isEmpty)
        #expect(up.nextBoundary == t0.addingTimeInterval(5))   // the countdown still ends by itself
    }

    @Test func aCountdownSurvivesEncoding() throws {
        var s = HoldTimerState.idle
        s.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], countdown: 5, restAfter: 45, now: t0)
        let again = try JSONDecoder().decode(HoldTimerState.self, from: JSONEncoder().encode(s))
        #expect(again == s)
        #expect(again.phase == .countdown(to: HoldSegment(setId: left, side: nil, targetSeconds: 30),
                                          endsAt: t0.addingTimeInterval(5), seconds: 5))
    }

    /// A hold saved by a build without the countdown (no countdown keys) comes back holding.
    @Test func aHoldSavedBeforeTheCountdownDecodes() throws {
        let json = """
        {"segments":[{"setId":"\(left.uuidString)","side":"left","targetSeconds":30}],"index":0,\
        "startedAt":\(t0.timeIntervalSinceReferenceDate),"restAfter":45}
        """
        let s = try JSONDecoder().decode(HoldTimerState.self, from: Data(json.utf8))
        #expect(s.phase == .holding(HoldSegment(setId: left, side: .left, targetSeconds: 30), startedAt: t0,
                                    endsAt: t0.addingTimeInterval(30)))
        #expect(s.restAfter == 45)
    }
}

/// Which sets a Start covers, and their targets (`HoldPlan`).
@MainActor
struct HoldPlanTests {
    @Test func aTimedSetHoldsForItsTargetElseLastTimes() {
        let set = WorkoutSet(workoutExerciseId: UUID(), sort: 0, holdS: 30)
        #expect(HoldPlan.segments(for: set, in: [set], tracking: .hold, previous: nil)
                == [HoldSegment(setId: set.id, side: nil, targetSeconds: 30)])
        let empty = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        #expect(HoldPlan.segments(for: empty, in: [empty], tracking: .hold, previous: SetSnapshot(holdS: 25)).first?.targetSeconds == 25)
        #expect(HoldPlan.segments(for: empty, in: [empty], tracking: .hold, previous: nil).first?.targetSeconds == nil)
        let timed = WorkoutSet(workoutExerciseId: UUID(), sort: 0, durationS: 60)
        #expect(HoldPlan.segments(for: timed, in: [timed], tracking: .duration, previous: nil).first?.targetSeconds == 60)
    }

    @Test func aTimedSetHoldsForThePlansTargetBeforeLastTimes() {
        let set = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        set.targetHoldS = 40
        #expect(HoldPlan.segments(for: set, in: [set], tracking: .hold, previous: SetSnapshot(holdS: 25)).first?.targetSeconds == 40)
        let timed = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        timed.targetDurationS = 90
        #expect(HoldPlan.segments(for: timed, in: [timed], tracking: .duration, previous: SetSnapshot(durationS: 60))
                    .first?.targetSeconds == 90)
    }

    @Test func aZeroSecondsTargetFallsBackToLastTimeElseCountsUp() {
        let zero = WorkoutSet(workoutExerciseId: UUID(), sort: 0, holdS: 0)
        #expect(HoldPlan.segments(for: zero, in: [zero], tracking: .hold, previous: SetSnapshot(holdS: 25)).first?.targetSeconds == 25)
        #expect(HoldPlan.segments(for: zero, in: [zero], tracking: .hold, previous: SetSnapshot(holdS: 0)).first?.targetSeconds == nil)
    }

    @Test func onlyTimedTrackingGetsATimer() {
        #expect(HoldPlan.isTimed(.hold) && HoldPlan.isTimed(.holdPerSide) && HoldPlan.isTimed(.duration))
        #expect(!HoldPlan.isTimed(.weightReps) && !HoldPlan.isTimed(.distanceDuration) && !HoldPlan.isTimed(.repsPerSide))
    }

    @Test func aLeftSideSetTakesTheRightSideRowAfterIt() {
        let wex = UUID()
        let l1 = WorkoutSet(workoutExerciseId: wex, sort: 0, side: .left, holdS: 30)
        let r1 = WorkoutSet(workoutExerciseId: wex, sort: 1, side: .right)
        let l2 = WorkoutSet(workoutExerciseId: wex, sort: 2, side: .left, holdS: 30)
        let sets = [l1, r1, l2]
        #expect(HoldPlan.segments(for: l1, in: sets, tracking: .holdPerSide, previous: nil)
                == [HoldSegment(setId: l1.id, side: .left, targetSeconds: 30),
                    HoldSegment(setId: r1.id, side: .right, targetSeconds: 30)])
        // Started on the right row: just that side (the next row is the next round's left).
        #expect(HoldPlan.segments(for: r1, in: sets, tracking: .holdPerSide, previous: nil).map(\.setId) == [r1.id])
        // The other side already logged: one side only.
        r1.completedAt = t0
        #expect(HoldPlan.segments(for: l1, in: sets, tracking: .holdPerSide, previous: nil).map(\.setId) == [l1.id])
    }
}

/// What a hold does to the live workout (`AppModel+Hold`).
@MainActor
struct HoldRecordingTests {
    func app() throws -> (AppModel, WorkoutSession) {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        app.context.insert(Exercise(id: "side-plank", name: "Side Plank", trackingType: .holdPerSide,
                                    muscles: [.init(muscleId: "abs", role: .primary)]))
        try app.context.save()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "side-plank", restS: 60, sets: [TemplateSet(holdS: 30), TemplateSet(holdS: 30)]),
        ])])
        try app.startPlannedWorkout(name: "Core", template: doc, plannedWorkoutId: UUID(), equipmentProfileId: nil)
        return (app, try #require(app.activeSession))
    }

    /// A tick logs the weight the row shows from last time; a hold the timer logs does the same.
    @Test func aTimerLoggedHoldTakesLastTimesWeight() throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        let past = Workout(name: "Last time", startedAt: t0, endedAt: t0.addingTimeInterval(1_800), needsSync: false)
        let pastWex = WorkoutExercise(workoutId: past.id, exerciseId: "side-plank", sort: 0, needsSync: false)
        app.context.insert(past); app.context.insert(pastWex)
        for (i, side) in [SetSide.left, .right, .left, .right].enumerated() {
            app.context.insert(WorkoutSet(workoutExerciseId: pastWex.id, sort: i, side: side, weightKg: 10 + Double(i),
                                          holdS: 30, completedAt: t0, needsSync: false))
        }
        try app.context.save()
        #expect(sets[1].weightKg == nil)
        app.holdRecorded([.recorded(setId: sets[1].id, seconds: 28, atZero: false, at: .now)])
        #expect(sets[1].holdS == 28)
        #expect(sets[1].weightKg == 11)   // the second row's previous
        // A weight typed in wins.
        sets[0].weightKg = 14
        app.holdRecorded([.recorded(setId: sets[0].id, seconds: 30, atZero: false, at: .now)])
        #expect(sets[0].weightKg == 14)
    }

    @Test func startingAHoldEndsTheRunningRestAndCoversBothSides() throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.restTimer.start(seconds: 90, detail: "")
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        #expect(!app.restTimer.isActive)
        #expect(app.holdTimer.state.segments.map(\.setId) == [sets[0].id, sets[1].id])
        #expect(app.holdTimer.state.currentSetId == sets[0].id)
        // Settings › Hold countdown, 5 s by default.
        #expect(app.holdTimer.state.countdownSeconds == TimeInterval(UserSettings.defaultHoldCountdownS))
        app.holdTimer.discard()
    }

    @Test func aRelaunchTakesTheSavedHoldBack() throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        #expect(session.savedHold == app.holdTimer.state)   // saved with the workout

        // A hold that ran out while the app was gone: logged on resume, and its rest follows from its end.
        var saved = HoldTimerState.idle
        saved.start([HoldSegment(setId: sets[1].id, side: .right, targetSeconds: 30)], now: .now.addingTimeInterval(-40))
        app.holdTimer.discard()
        session.saveHold(saved)
        app.resumeLiveWorkout(session)
        #expect(sets[1].holdS == 30)
        #expect(sets[1].isCompleted)
        #expect(app.restTimer.isActive)
        #expect(session.savedHold == nil)
        app.restTimer.skip()

        // One still running comes back running.
        saved.start([HoldSegment(setId: sets[0].id, side: .left, targetSeconds: 30)], now: .now)
        session.saveHold(saved)
        app.resumeLiveWorkout(session)
        #expect(app.holdTimer.state.currentSetId == sets[0].id)
        app.holdTimer.discard()
    }

    @Test func removingTheHeldSetOrExerciseDiscardsTheHold() throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        try session.removeSet(sets[1])   // the right side it would time next
        #expect(!app.holdTimer.isActive)
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        try session.removeExercise(wex)
        #expect(!app.holdTimer.isActive)
    }

    /// Review: a lock-screen tap made while switching sides arrived after the right side had started and stopped it at
    /// ~0 s. The intent names the phase it was tapped in.
    @Test func aStopTappedWhileSwitchingNeverStopsTheNextSide() async throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        app.holdTimer.startNext()   // past the countdown: the left side runs
        app.holdTimer.stop()        // left logged: switching to the right
        app.holdTimer.startNext()   // the right side runs
        let workoutId = session.workout.id.wireString
        await app.stopHold(workoutId: workoutId, setId: sets[1].id.wireString, switching: true)
        #expect(app.holdTimer.state.currentSetId == sets[1].id)
        await app.stopHold(workoutId: workoutId, setId: sets[1].id.wireString, switching: false)
        #expect(!app.holdTimer.isActive)
        #expect(sets[1].isCompleted)
        app.restTimer.skip()
    }

    /// The lock screen's tick during the countdown: the hold goes and nothing is logged.
    @Test func aStopTappedDuringTheCountdownLogsNothing() async throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.startHold(sets[0], of: wex, in: session, previous: nil)
        let workoutId = session.workout.id.wireString
        await app.stopHold(workoutId: workoutId, setId: sets[0].id.wireString, switching: false)
        #expect(app.holdTimer.isActive)   // tapped while holding: the countdown is not that phase
        await app.stopHold(workoutId: workoutId, setId: sets[0].id.wireString, switching: true)
        #expect(!app.holdTimer.isActive)
        #expect(!sets[0].isCompleted)
        #expect(!app.restTimer.isActive)
    }

    @Test func aRecordedSideFillsInItsSetAndTicksItThenTheRestFollows() throws {
        let (app, session) = try app()
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        app.holdRecorded([.recorded(setId: sets[0].id, seconds: 22, atZero: false, at: .now)])
        #expect(sets[0].holdS == 22)
        #expect(sets[0].isCompleted)
        #expect(!app.restTimer.isActive)   // no rest between the sides
        app.holdRecorded([.recorded(setId: sets[1].id, seconds: 30, atZero: true, at: .now),
                          .finished(setId: sets[1].id, at: .now)])
        #expect(sets[1].holdS == 30)
        #expect(app.restTimer.isActive)
        // A hold that ended while the app was in the background: its rest counts from then.
        app.restTimer.skip()
        app.holdRecorded([.finished(setId: sets[1].id, at: .now.addingTimeInterval(-20))])
        #expect(app.restTimer.state.remaining(at: .now) <= 40.5)
        app.restTimer.skip()
    }
}

@MainActor
final class RecordingHoldPresenter: HoldAlertPresenting {
    var shown: [[HoldAlert]] = []
    var cancels = 0
    func show(_ alerts: [HoldAlert], exerciseName: String) { shown.append(alerts) }
    func cancel() { cancels += 1 }
}

@MainActor
struct HoldTimerControllerTests {
    @Test func schedulesTheBackgroundAlertsAndAlertsInAppAtZero() {
        let presenter = RecordingHoldPresenter()
        let alert = RecordingEndAlert()
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: presenter, endAlert: alert, clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], exerciseName: "Hollow hold")
        #expect(presenter.shown == [[HoldAlert(at: t0.addingTimeInterval(30), kind: .done)]])
        now = t0.addingTimeInterval(30.5)
        timer.checkBoundary()
        timer.checkBoundary()
        #expect(alert.count == 1)
        #expect(received.count == 2)
        #expect(!timer.isActive)
        #expect(presenter.cancels == 1)
    }

    @Test func aLateBoundaryRecordsWithoutTheInAppAlert() {
        let alert = RecordingEndAlert()
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: RecordingHoldPresenter(), endAlert: alert, clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], exerciseName: "Plank")
        now = t0.addingTimeInterval(300)   // back from the background: the notification played
        timer.checkBoundary()
        #expect(alert.count == 0)
        #expect(received.first == .recorded(setId: left, seconds: 30, atZero: true, at: t0.addingTimeInterval(30)))
    }

    /// Review: after a relaunch the hold was gone. `restore` takes back the saved one and catches it up; with nothing
    /// to restore the pending hold notifications go.
    @Test func restoreCatchesUpOrClearsThePendingAlerts() {
        let presenter = RecordingHoldPresenter()
        let alert = RecordingEndAlert()
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: presenter, endAlert: alert, clock: { t0.addingTimeInterval(100) })
        timer.onEvents = { received += $0 }
        timer.restore(nil, exerciseName: "")
        #expect(presenter.cancels == 1)
        var saved = HoldTimerState.idle
        saved.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], now: t0)
        timer.restore(saved, exerciseName: "Plank")
        #expect(received == [.recorded(setId: left, seconds: 30, atZero: true, at: t0.addingTimeInterval(30)),
                             .finished(setId: left, at: t0.addingTimeInterval(30))])
        #expect(alert.count == 0)   // long over: its notification played
        #expect(!timer.isActive)
    }

    /// Review: a hold whose set was deleted ran on unseen (and still said "Hold done").
    @Test func aHoldWhoseSetIsGoneIsDiscarded() {
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: RecordingHoldPresenter(), clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                     HoldSegment(setId: right, side: .right, targetSeconds: 30)], exerciseName: "Side plank")
        timer.discard(ifCovers: [UUID()])
        #expect(timer.isActive)
        timer.discard(ifCovers: [right])
        #expect(!timer.isActive)

        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], exerciseName: "Plank")
        timer.setExists = { _ in false }
        now = t0.addingTimeInterval(30)
        timer.checkBoundary()
        #expect(!timer.isActive)
        #expect(received.isEmpty)
    }

    /// Review: Done on the right row while switching sides cancelled the hold and left the set unticked. Now the row's
    /// tick is its own (the hold just goes); on the side being held it stops the hold.
    @Test func aTickWhileSwitchingIsTheSetsOwn() {
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: RecordingHoldPresenter(), clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: .left, targetSeconds: 30),
                     HoldSegment(setId: right, side: .right, targetSeconds: 30)], exerciseName: "Side plank")
        now = t0.addingTimeInterval(10)
        #expect(timer.setTicked(left))   // consumed: the hold stops and logs 10 s
        #expect(received == [.recorded(setId: left, seconds: 10, atZero: false, at: now)])
        #expect(!timer.setTicked(right))  // switching to it: not consumed, the hold goes quietly
        #expect(!timer.isActive)
        #expect(received.count == 1)
        #expect(!timer.setTicked(left))   // no hold: an ordinary tick
    }

    /// Go: the countdown ending in the app plays the rest-over sound and haptic (the user is in position, not looking).
    /// Noticed late, it is quiet.
    @Test func theCountdownEndsWithTheInAppAlert() {
        let presenter = RecordingHoldPresenter()
        let alert = RecordingEndAlert()
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: presenter, endAlert: alert, clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], countdown: 5, exerciseName: "L-sit")
        #expect(presenter.shown == [[HoldAlert(at: t0.addingTimeInterval(35), kind: .done)]])
        now = t0.addingTimeInterval(5.2)
        timer.checkBoundary()
        #expect(alert.count == 1)
        #expect(received.isEmpty)
        #expect(timer.state.phase == .holding(HoldSegment(setId: left, side: nil, targetSeconds: 30),
                                              startedAt: t0.addingTimeInterval(5), endsAt: t0.addingTimeInterval(35)))

        now = t0
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], countdown: 5, exerciseName: "L-sit")
        now = t0.addingTimeInterval(20)
        timer.checkBoundary()
        #expect(alert.count == 1)
        #expect(timer.isActive)
    }

    /// Done during the countdown is the set's own, as while switching: the hold goes unrecorded.
    @Test func aTickDuringTheCountdownIsTheSetsOwn() {
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: RecordingHoldPresenter(), clock: { t0.addingTimeInterval(2) })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], countdown: 5, exerciseName: "L-sit")
        #expect(!timer.setTicked(left))
        #expect(!timer.isActive)
        #expect(received.isEmpty)
    }

    @Test func stopAndCancelRemoveThePendingAlert() {
        let presenter = RecordingHoldPresenter()
        var now = t0
        var received: [HoldTimerState.Event] = []
        let timer = HoldTimerController(presenter: presenter, clock: { now })
        timer.onEvents = { received += $0 }
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], exerciseName: "Plank")
        now = t0.addingTimeInterval(10)
        timer.stop()
        #expect(received.first == .recorded(setId: left, seconds: 10, atZero: false, at: now))
        #expect(presenter.cancels == 1)
        timer.start([HoldSegment(setId: left, side: nil, targetSeconds: 30)], exerciseName: "Plank")
        timer.cancel()
        #expect(presenter.cancels == 2)
        #expect(!timer.isActive)
    }
}
