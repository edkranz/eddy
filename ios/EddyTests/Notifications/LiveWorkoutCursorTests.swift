import Foundation
import Testing
@testable import Eddy

@Suite struct LiveWorkoutCursorTests {
    func ex(_ superset: String? = nil, _ sets: [CursorSet]) -> CursorExercise {
        CursorExercise(id: UUID(), superset: superset, sets: sets)
    }
    func set(done: Bool = false, side: SetSide? = nil) -> CursorSet { CursorSet(id: UUID(), completed: done, side: side) }

    @Test func followsExerciseOrderAndSkipsCompletedSets() {
        let a = ex(nil, [set(done: true), set(), set()])
        let b = ex(nil, [set()])
        #expect(LiveWorkoutCursor.next([a, b])?.setId == a.sets[1].id)
        #expect(LiveWorkoutCursor.following([a, b])?.setId == a.sets[2].id)
        #expect(LiveWorkoutCursor.next([a, b], skipped: [a.sets[1].id, a.sets[2].id])?.setId == b.sets[0].id)
    }

    @Test func supersetsGoRoundRobin() {
        let a = ex("A", [set(), set()])
        let b = ex("A", [set(), set(), set()])
        let c = ex(nil, [set()])
        let order = LiveWorkoutCursor.order([a, b, c]).map(\.setId)
        #expect(order == [a.sets[0].id, b.sets[0].id, a.sets[1].id, b.sets[1].id, b.sets[2].id, c.sets[0].id])
    }

    @Test func perSideRowsStayTogetherInsideASuperset() {
        let split = ex("A", [set(side: .left), set(side: .right), set(side: .left), set(side: .right)])
        let curl = ex("A", [set(), set()])
        let order = LiveWorkoutCursor.order([split, curl]).map(\.setId)
        #expect(order == [split.sets[0].id, split.sets[1].id, curl.sets[0].id, split.sets[2].id, split.sets[3].id, curl.sets[1].id])
    }

    /// The live workout scrolls to this row after a tick. The input may predate the tick, so the ticked set counts as
    /// done either way.
    @Test func afterATickTheListScrollsToTheCursorsNextSet() {
        let a = ex(nil, [set(done: true), set(), set()])
        let b = ex(nil, [set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: a.sets[1].id, [a, b]) == a.sets[2].id)
        // The last set of an exercise: the next exercise's first.
        let doneA = ex(nil, [set(done: true), set(done: true)])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: doneA.sets[1].id, [doneA, b]) == b.sets[0].id)
        // An earlier set still open: back up to it, like the inverse row.
        let earlier = ex(nil, [set(), set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: a.sets[2].id, [earlier, a]) == earlier.sets[0].id)
    }

    @Test func afterATickInASupersetTheListScrollsToTheOtherExercise() {
        let a = ex("A", [set(), set()])
        let b = ex("A", [set(), set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: a.sets[0].id, [a, b]) == b.sets[0].id)
        let a1Done = ex("A", [set(done: true), set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: b.sets[0].id, [a1Done, b]) == a1Done.sets[1].id)
        // Per-side rows stay together: left, then right, then the partner.
        let split = ex("B", [set(side: .left), set(side: .right)])
        let curl = ex("B", [set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: split.sets[0].id, [split, curl]) == split.sets[1].id)
    }

    @Test func noScrollAfterTheLastSet() {
        let a = ex(nil, [set(done: true), set()])
        #expect(LiveWorkoutCursor.scrollTarget(afterTicking: a.sets[1].id, [a]) == nil)
    }

    @Test func nilWhenEverySetIsDoneOrSkipped() {
        let a = ex(nil, [set(done: true), set()])
        #expect(LiveWorkoutCursor.next([a], skipped: [a.sets[1].id]) == nil)
        #expect(LiveWorkoutCursor.next([]) == nil)
    }
}

@Suite struct WorkoutActivityReconcilerTests {
    @Test func withoutALiveWorkoutEveryActivityEnds() {
        let d = WorkoutActivityReconciler.decide(activities: [(id: "a", workoutId: "w1"), (id: "b", workoutId: "w2")], liveWorkoutId: nil)
        #expect(d == .init(adopt: nil, end: ["a", "b"]))
    }

    @Test func adoptsTheNewestActivityOfTheLiveWorkoutAndEndsTheRest() {
        let d = WorkoutActivityReconciler.decide(
            activities: [(id: "a", workoutId: "w1"), (id: "b", workoutId: "w2"), (id: "c", workoutId: "w1")], liveWorkoutId: "w1")
        #expect(d == .init(adopt: "c", end: ["a", "b"]))
    }

    @Test func nothingToAdoptAfterAKilledAppWithoutActivity() {
        let d = WorkoutActivityReconciler.decide(activities: [], liveWorkoutId: "w1")
        #expect(d == .init(adopt: nil, end: []))
    }
}

@Suite struct RestTimerPauseTests {
    @Test func pauseFreezesTheRemainingTimeAndResumeContinuesIt() {
        var s = RestTimerState.idle
        s.start(seconds: 90, now: t0)
        s.pause(now: t0.addingTimeInterval(30))
        #expect(s.isPaused)
        #expect(!s.isRunning(at: t0.addingTimeInterval(31)))
        #expect(s.isActive(at: t0.addingTimeInterval(500)))
        #expect(s.remaining(at: t0.addingTimeInterval(500)) == 60)
        s.adjust(by: 15, now: t0.addingTimeInterval(500))
        #expect(s.remaining(at: t0.addingTimeInterval(500)) == 75)
        s.resume(now: t0.addingTimeInterval(600))
        #expect(!s.isPaused)
        #expect(s.remaining(at: t0.addingTimeInterval(610)) == 65)
    }

    @Test func pausingAnEndedRestDoesNothing() {
        var s = RestTimerState.idle
        s.start(seconds: 10, now: t0)
        s.pause(now: t0.addingTimeInterval(20))
        #expect(!s.isPaused)
    }

    @MainActor
    @Test func pauseRemovesTheAlertAndResumeSchedulesItAgain() {
        let presenter = RecordingPresenter()
        var now = t0
        var changes = 0
        let timer = RestTimerController(presenter: presenter, clock: { now })
        timer.onChange = { changes += 1 }
        timer.start(seconds: 90, detail: "Next: Bench")
        now = t0.addingTimeInterval(30)
        timer.togglePause()
        #expect(timer.state.isPaused)
        now = t0.addingTimeInterval(100)
        timer.togglePause()
        #expect(presenter.events == ["show 90 Next: Bench", "cancel", "show 160 Next: Bench"])
        #expect(changes == 3)
    }
}
