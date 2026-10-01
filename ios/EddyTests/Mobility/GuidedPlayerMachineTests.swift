import Foundation
import Testing
@testable import Eddy

@Suite struct GuidedPlayerMachineTests {
    func hold(_ step: Int, side: GuidedSide?, secs: Double, at time: Date, tracking: String = "hold_per_side") -> LoggedHold {
        LoggedHold(stepIndex: step, itemIndex: 0, setIndex: 0, exerciseId: "ex0", trackingType: tracking,
                   side: side, holdS: secs, durationS: nil, reps: nil, completedAt: time)
    }

    @Test func startAnnouncesTheFirstExercise() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        let first = m.start(at: t0)
        #expect(first == [.haptic(.stepStart), .speak("Get ready. First up: Pigeon Stretch.")])
        #expect(m.phase == .running)
        #expect(m.index == 0)
        #expect(m.remaining(at: at(4)) == 6)
        let again = m.start(at: at(1))
        #expect(again.isEmpty)
    }

    @Test func startWithNoStepsFinishesImmediately() {
        var m = GuidedPlayerMachine(steps: [])
        let started = m.start(at: t0)
        let ticked = m.tick(at: at(5))
        #expect(started == [.finished])
        #expect(m.phase == .finished)
        #expect(ticked.isEmpty)
    }

    @Test func autoAdvancesAtTheDeadlineAndNamesTheSide() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        let early = m.tick(at: at(5))
        let atDeadline = m.tick(at: at(10))
        #expect(early.isEmpty)
        #expect(atDeadline == [.haptic(.stepStart), .speak("Pigeon Stretch, left side.")])
        #expect(m.index == 1)
    }

    @Test func completedHoldIsLoggedWithSideAndDeadlineTime() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        _ = m.tick(at: at(10))
        let atSwitch = m.tick(at: at(40))
        let atRight = m.tick(at: at(45))
        #expect(atSwitch == [.log(hold(1, side: .left, secs: 30, at: at(40))), .haptic(.stepStart), .speak("Switch sides.")])
        #expect(atRight == [.haptic(.stepStart), .speak("Go.")])
    }

    @Test func tenSecondCueOnlyForHoldsOfTwentySecondsOrMore() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        _ = m.tick(at: at(10))
        let cue = m.tick(at: at(30.1))
        let quiet = m.tick(at: at(30.3))
        #expect(cue == [.speak("10 seconds")])
        #expect(quiet.isEmpty)

        var short = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 15)])
        _ = short.start(at: t0)
        _ = short.tick(at: at(10))
        let none = short.tick(at: at(15.1))
        #expect(none.isEmpty)
    }

    @Test func countdownHapticsFireOncePerSecondInTheLastThree() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        _ = m.tick(at: at(10))
        let three = m.tick(at: at(37.2))
        let repeatThree = m.tick(at: at(37.4))
        let two = m.tick(at: at(38.1))
        let one = m.tick(at: at(39.05))
        #expect(three == [.haptic(.countdown)])
        #expect(repeatThree.isEmpty)
        #expect(two == [.haptic(.countdown)])
        #expect(one == [.haptic(.countdown)])
    }

    @Test func catchUpAfterLongGapLogsEachHoldOnceAndStaysQuiet() {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        let effects = m.tick(at: at(100))
        let after = m.tick(at: at(100.2))
        #expect(effects == [.log(hold(1, side: .left, secs: 30, at: at(40))), .log(hold(3, side: .right, secs: 30, at: at(75)))])
        #expect(m.index == 5)
        #expect(m.remaining(at: at(100)) == 30)
        #expect(after.isEmpty)
    }

    @Test func naturalEndFinishesWithCompletionCue() {
        var m = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 20)])
        _ = m.start(at: t0)
        let effects = m.tick(at: at(30))
        let later = m.tick(at: at(40))
        let finishAgain = m.finish(at: at(40))
        #expect(effects == [.log(hold(1, side: nil, secs: 20, at: at(30), tracking: "hold")),
                            .haptic(.finish), .speak(GuidedPlayerMachine.completeText), .finished])
        #expect(m.phase == .finished)
        #expect(later.isEmpty)
        #expect(finishAgain.isEmpty)
    }

    @Test func finishedAtIsTheRoutinesEndNotWhenTheAppNoticed() {
        var natural = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 20)])
        _ = natural.start(at: t0)
        #expect(natural.finishedAt == nil)
        _ = natural.tick(at: at(100))
        #expect(natural.finishedAt == at(30))

        var early = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 20)])
        _ = early.start(at: t0)
        _ = early.finish(at: at(15))
        #expect(early.finishedAt == at(15))
    }

    @Test func finishEarlyLogsThePartialHoldIfAtLeastFiveSeconds() {
        var a = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 60)])
        _ = a.start(at: t0)
        _ = a.tick(at: at(10))
        let long = a.finish(at: at(40))
        #expect(long == [.log(hold(1, side: nil, secs: 30, at: at(40), tracking: "hold")), .haptic(.finish), .finished])
        #expect(a.phase == .finished)

        var b = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 60)])
        _ = b.start(at: t0)
        _ = b.tick(at: at(10))
        let short = b.finish(at: at(13))
        #expect(short == [.haptic(.finish), .finished])
    }

    @Test func durationAndRepDrillsLogTheRightFields() {
        var m = GuidedPlayerMachine(steps: [
            StepFactory.prepare("Cat-Cow"),
            StepFactory.work("Cat-Cow", 45, tracking: "duration"),
            StepFactory.transition(next: "Hip CARs", 5),
            StepFactory.work("Hip CARs", 30, side: .left, tracking: "reps_per_side", reps: 5, item: 1),
        ])
        _ = m.start(at: t0)
        let effects = m.tick(at: at(90))
        let logged = logs(effects)
        #expect(logged.map(\.durationS) == [45, 30])
        #expect(logged.map(\.holdS) == [nil, nil])
        #expect(logged.map(\.reps) == [nil, 5])
        #expect(effects.last == .finished)
    }

    @Test func cueTextCoversEveryStepKind() {
        #expect(GuidedPlayerMachine.cueText(for: StepFactory.transition(next: "Cat-Cow"), previous: nil) == "Rest. Next: Cat-Cow.")
        #expect(GuidedPlayerMachine.cueText(for: StepFactory.work("Hip CARs", 30, side: .right, tracking: "reps_per_side", reps: 5), previous: nil)
                == "Hip CARs, 5 reps, right side.")
        #expect(GuidedPlayerMachine.cueText(for: StepFactory.work("Deep Squat Hold", 60), previous: nil) == "Deep Squat Hold.")
    }
}
