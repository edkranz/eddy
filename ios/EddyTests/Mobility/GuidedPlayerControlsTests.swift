import Foundation
import Testing
@testable import Eddy

@Suite struct GuidedPlayerControlsTests {
    /// Started at t0 and ticked into Pigeon L (index 1, started at 10 s, 30 s long).
    func inLeftHold() -> GuidedPlayerMachine {
        var m = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        _ = m.start(at: t0)
        _ = m.tick(at: at(10))
        return m
    }

    func leftHold(secs: Double, at time: Date) -> LoggedHold {
        LoggedHold(stepIndex: 1, itemIndex: 0, setIndex: 0, exerciseId: "ex0", trackingType: "hold_per_side",
                   side: .left, holdS: secs, durationS: nil, reps: nil, completedAt: time)
    }

    @Test func pauseFreezesTheClockAndResumeShiftsTheDeadline() {
        var m = inLeftHold()
        let paused = m.pause(at: at(20))
        #expect(paused == [.speak("Paused.")])
        #expect(m.phase == .paused)
        #expect(m.remaining(at: at(100)) == 20)
        let frozen = m.tick(at: at(100))
        #expect(frozen.isEmpty)
        let resumed = m.resume(at: at(100))
        #expect(resumed == [.speak("Resuming.")])
        #expect(m.remaining(at: at(100)) == 20)
        let done = m.tick(at: at(120))
        #expect(done.first == .log(leftHold(secs: 30, at: at(120))))
    }

    @Test func pauseSettlesOverdueStepsFirst() {
        var m = inLeftHold()
        let effects = m.pause(at: at(42))
        #expect(effects.first == .log(leftHold(secs: 30, at: at(40))))
        #expect(effects.last == .speak("Paused."))
        #expect(m.index == 2)
        #expect(m.phase == .paused)
    }

    @Test func skipLogsTheElapsedPartOfAHoldAndAdvances() {
        var m = inLeftHold()
        let effects = m.skip(at: at(30))
        #expect(effects == [.log(leftHold(secs: 20, at: at(30))), .haptic(.stepStart), .speak("Switch sides.")])
        #expect(m.index == 2)
        #expect(m.remaining(at: at(30)) == 5)
    }

    @Test func skipUnderFiveSecondsLogsNothing() {
        var m = inLeftHold()
        let effects = m.skip(at: at(12))
        #expect(effects == [.haptic(.stepStart), .speak("Switch sides.")])
    }

    @Test func skipWhilePausedResumesOnTheNextStep() {
        var m = inLeftHold()
        _ = m.pause(at: at(20))
        let effects = m.skip(at: at(60))
        #expect(logs(effects) == [leftHold(secs: 10, at: at(60))])
        #expect(m.phase == .running)
        #expect(m.index == 2)
        #expect(m.remaining(at: at(60)) == 5)
    }

    @Test func backAfterThreeSecondsRestartsTheCurrentStep() {
        var m = inLeftHold()
        let effects = m.back(at: at(30))
        #expect(effects == [.haptic(.stepStart), .speak("Pigeon Stretch, left side.")])
        #expect(m.index == 1)
        #expect(m.remaining(at: at(30)) == 30)
    }

    @Test func backWithinThreeSecondsGoesToPreviousWorkStepAndRelogsSameStep() {
        var m = inLeftHold()
        _ = m.tick(at: at(40))   // L logged; switch starts
        _ = m.tick(at: at(45))   // R starts
        _ = m.back(at: at(46))   // 1 s into R → back to L, skipping the switch step
        #expect(m.index == 1)
        let effects = m.tick(at: at(76))
        let relog = logs(effects)
        #expect(relog.map(\.stepIndex) == [1])
        #expect(relog.first?.completedAt == at(76))
    }

    @Test func backOnTheFirstWorkStepRestartsIt() {
        var m = inLeftHold()
        _ = m.back(at: at(11))
        #expect(m.index == 1)
        #expect(m.remaining(at: at(11)) == 30)
    }

    @Test func upcomingBoundariesListStepStartsAndCompletion() {
        var m = GuidedPlayerMachine(steps: Array(StepFactory.pigeonThenSquat.prefix(4)))
        _ = m.start(at: t0)
        let expected: [GuidedPlayerMachine.Boundary] = [
            .init(fireAt: at(10), text: "Pigeon Stretch, left side."),
            .init(fireAt: at(40), text: "Switch sides."),
            .init(fireAt: at(45), text: "Pigeon Stretch, right side."),
            .init(fireAt: at(75), text: "Routine complete."),
        ]
        #expect(m.upcomingBoundaries(limit: 10) == expected)
        #expect(m.upcomingBoundaries(limit: 2).count == 2)
        _ = m.pause(at: at(1))
        #expect(m.upcomingBoundaries(limit: 10).isEmpty)
    }

    @Test func controlsAreNoOpsWhenIdleOrFinished() {
        var idle = GuidedPlayerMachine(steps: StepFactory.pigeonThenSquat)
        let idleResults = [idle.pause(at: t0), idle.resume(at: t0), idle.skip(at: t0), idle.back(at: t0)]
        let idleAllEmpty = idleResults.allSatisfy { $0.isEmpty }
        #expect(idleAllEmpty)
        #expect(idle.phase == .idle)

        var done = GuidedPlayerMachine(steps: [StepFactory.prepare("X"), StepFactory.work("X", 20)])
        _ = done.start(at: t0)
        _ = done.tick(at: at(60))
        let doneResults = [done.skip(at: at(61)), done.back(at: at(61)), done.pause(at: at(61))]
        let doneAllEmpty = doneResults.allSatisfy { $0.isEmpty }
        #expect(doneAllEmpty)
        #expect(done.phase == .finished)
    }
}
