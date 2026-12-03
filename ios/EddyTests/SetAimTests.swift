import Foundation
import Testing
@testable import Eddy

/// A set aims for the plan's targets, else last time's (`SetAim`).
@MainActor
struct SetAimTests {
    let lastTime = SetSnapshot(weightKg: 70, addedKg: 5, reps: 9, holdS: 25, durationS: 50, distanceM: 900)

    @Test func thePlansTargetsBeatLastTime() {
        let targets = SetTargets(repsMin: 8, repsMax: 10, weightKg: 80, holdS: 30, durationS: 60, distanceM: 1000)
        let aim = SetAim.resolve(SetSnapshot(), targets: targets, previous: lastTime)
        #expect(aim.weightKg == 80)
        #expect(aim.reps == 10)   // the top of the range: double progression climbs to it
        #expect(aim.holdS == 30)
        #expect(aim.durationS == 60)
        #expect(aim.distanceM == 1000)
    }

    @Test func aFieldThePlanLeavesEmptyTakesLastTimes() {
        let aim = SetAim.resolve(SetSnapshot(), targets: SetTargets(repsMin: 8, repsMax: 10), previous: lastTime)
        #expect(aim.weightKg == 70)
        #expect(aim.reps == 10)
        #expect(aim.holdS == 25)
        #expect(SetAim.resolve(SetSnapshot(), targets: SetTargets(), previous: nil) == SetSnapshot())
    }

    @Test func typedValuesWin() {
        let typed = SetSnapshot(weightKg: 75, reps: 7)
        let aim = SetAim.resolve(typed, targets: SetTargets(repsMin: 8, repsMax: 10, weightKg: 80), previous: lastTime)
        #expect(aim.weightKg == 75)
        #expect(aim.reps == 7)
    }

    @Test func aSingleRepTargetIsTheAim() {
        #expect(SetTargets(repsMin: 8).reps == 8)
        #expect(SetTargets(repsMax: 12).reps == 12)
        #expect(SetTargets(repsMin: 8, repsMax: 8).reps == 8)
    }

    /// A bodyweight load is one choice: the plan's assist is never paired with last time's added load, and a typed
    /// load keeps the other kind empty.
    @Test func bodyweightLoadIsOneChoice() {
        let assisted = SetAim.resolve(SetSnapshot(), targets: SetTargets(assistKg: 15), previous: lastTime)
        #expect(assisted.assistKg == 15)
        #expect(assisted.addedKg == nil)
        let fromLastTime = SetAim.resolve(SetSnapshot(), targets: SetTargets(), previous: lastTime)
        #expect(fromLastTime.addedKg == 5)
        let banded = SetAim.resolve(SetSnapshot(assistKg: 10), targets: SetTargets(addedKg: 10), previous: lastTime)
        #expect(banded.assistKg == 10)
        #expect(banded.addedKg == nil)
    }

    /// "Bodyweight" from the load menu logs no load, not last time's added weight or the plan's assist.
    @Test func choosingBodyweightLogsNoLoad() {
        let plain = SetAim.resolve(SetSnapshot(), targets: SetTargets(bodyweightOnly: true), previous: lastTime)
        #expect(plain.addedKg == nil)
        #expect(plain.assistKg == nil)
        let set = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        set.targets = SetTargets(bodyweightOnly: true)
        #expect(set.targetBodyweightOnly == true)
        #expect(set.aim(previous: lastTime).addedKg == nil)
        set.targets = SetTargets()
        #expect(set.targetBodyweightOnly == nil)
    }

    /// 0 s is no target: a hold falls back to last time's.
    @Test func aZeroSecondTargetIsNoTarget() {
        #expect(SetAim.resolve(SetSnapshot(), targets: SetTargets(holdS: 0), previous: lastTime).holdS == 25)
    }

    @Test func theRepsPlaceholderShowsTheSetsAimElseLastTimes() {
        #expect(SetAim.repsPlaceholder(targets: SetTargets(repsMin: 8, repsMax: 10, repsTarget: 9), previous: lastTime) == "9")
        #expect(SetAim.repsPlaceholder(targets: SetTargets(repsMin: 8, repsMax: 10), previous: lastTime) == "10")
        #expect(SetAim.repsPlaceholder(targets: SetTargets(repsMin: 8), previous: lastTime) == "8")
        #expect(SetAim.repsPlaceholder(targets: SetTargets(), previous: lastTime) == "9")
        #expect(SetAim.repsPlaceholder(targets: SetTargets(), previous: nil) == nil)
    }

    /// A tick logs the coach's per-set aim (9/9/8), not the top of the range.
    @Test func aTickLogsThePerSetAim() {
        let targets = SetTargets(repsMin: 8, repsMax: 10, repsTarget: 8)
        #expect(SetAim.resolve(SetSnapshot(), targets: targets, previous: lastTime).reps == 8)
    }

    @Test func theRangeShowsUnderTheNameOnlyForARange() {
        #expect(SetAim.rangeText([SetTargets(repsMin: 8, repsMax: 10, repsTarget: 9)]) == "Range 8–10 reps")
        #expect(SetAim.rangeText([SetTargets(repsMin: 8, repsMax: 8)]) == nil)
        #expect(SetAim.rangeText([]) == nil)
    }

    @Test func theExercisesOwnRangeShowsWhenThePlanHasNone() {
        #expect(SetAim.rangeText([], stored: (min: 6, max: 8)) == "Range 6–8 reps")
        #expect(SetAim.rangeText([SetTargets(repsMin: 8, repsMax: 8)], stored: (min: 10, max: nil)) == "Range 10 reps")
        // The plan's own range wins.
        #expect(SetAim.rangeText([SetTargets(repsMin: 8, repsMax: 10)], stored: (min: 6, max: 8)) == "Range 8–10 reps")
        #expect(SetAim.rangeText([], stored: (min: nil, max: nil)) == nil)
    }

    @Test func theDeloadExplanationNamesItsReasons() {
        let text = NextTargetHint.explanation(reasons: ["e1rm_stall", "no_deload_8w", "other"])
        #expect(text.contains("lighter week"))
        #expect(text.contains("stopped rising"))
        #expect(text.contains("8 weeks"))
        #expect(!NextTargetHint.explanation(reasons: []).contains("Why now"))
    }

    @Test func targetsComeFromTheTemplateSet() {
        let t = TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80, addedKg: 5, assistKg: 10, holdS: 20, durationS: 30,
                            distanceM: 400, rirTarget: 2, repsTarget: 7)
        #expect(SetTargets(t) == SetTargets(repsMin: 6, repsMax: 8, weightKg: 80, addedKg: 5, assistKg: 10, holdS: 20,
                                            durationS: 30, distanceM: 400, rir: 2, repsTarget: 7))
        let set = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        set.targets = SetTargets(t)
        #expect(set.targets == SetTargets(t))
        #expect(set.targetRepsMax == 8)
        #expect(set.targetReps == 7)
        #expect(set.targetRir == 2)
    }
}
