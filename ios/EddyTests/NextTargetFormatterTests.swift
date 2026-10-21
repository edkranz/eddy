import Foundation
import Testing
@testable import Eddy

struct NextTargetFormatterTests {
    private let kg = UnitFormatter(system: .metric)
    private let lb = UnitFormatter(system: .imperial)
    private func target(_ action: TrainingState.NextTarget.Action, weight: Double? = nil, added: Double? = nil,
                        assist: Double? = nil, reps: [Int]? = nil, hold: [Double]? = nil) -> TrainingState.NextTarget {
        .init(action: action, weightKg: weight, addedKg: added, assistKg: assist, reps: reps, holdS: hold,
              repsMin: 6, repsMax: 10, rirTarget: 2)
    }

    @Test func increaseLoad() {
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 102.5, reps: [6, 6, 6]), units: kg) == "Next: 102.5 kg · 3 × 6")
    }
    @Test func addRepBodyweight() {
        #expect(NextTargetFormatter.text(target(.addRep, added: 0, reps: [9, 8, 8]), units: kg) == "Next: bodyweight · 9/8/8 reps")
    }
    @Test func weightedAndAssisted() {
        #expect(NextTargetFormatter.text(target(.increaseLoad, added: 12.5, reps: [6, 6]), units: kg) == "Next: BW + 12.5 kg · 2 × 6")
        #expect(NextTargetFormatter.text(target(.reduceAssist, added: 0, assist: 11.5, reps: [6, 6, 6]), units: kg) == "Next: assist 11.5 kg · 3 × 6")
    }
    @Test func repeatHoldAndProgression() {
        #expect(NextTargetFormatter.text(target(.repeatSame, weight: 100, reps: [12, 12, 12]), units: kg) == "Next: 100 kg · 3 × 12 at RIR 2")
        #expect(NextTargetFormatter.text(target(.addHold, hold: [40, 35, 32]), units: kg) == "Next: holds 40/35/32 s")
        #expect(NextTargetFormatter.text(target(.nextProgression, hold: [30]), units: kg) == "Next: move to the harder progression")
    }
    @Test func loadedHoldsCarryTheirWeight() {
        #expect(NextTargetFormatter.text(target(.addHold, weight: 16, hold: [32, 30]), units: kg) == "Next: 16 kg · holds 32/30 s")
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 18, hold: [35, 35, 35]), units: kg)
                == "Next: 18 kg · holds 35/35/35 s")
        #expect(NextTargetFormatter.text(target(.repeatSame, weight: 16, hold: [45, 45]), units: kg) == "Next: 16 kg · holds 45/45 s")
    }
    @Test func aLoadedHoldNeverShowsZeroKg() {
        #expect(NextTargetFormatter.text(target(.addHold, weight: 0, hold: [32, 30]), units: kg) == "Next: holds 32/30 s")
    }
    @Test func repeatWithoutRIRWhenEffortIsNotLogged() {
        #expect(NextTargetFormatter.text(target(.repeatSame, weight: 100, reps: [12, 12, 12]), units: kg, showRIR: false)
                == "Next: 100 kg · 3 × 12")
    }
    @Test func unknownOrEmptyGivesNil() {
        #expect(NextTargetFormatter.text(target(.unknown), units: kg) == nil)
        #expect(NextTargetFormatter.text(target(.addRep, weight: 100, reps: []), units: kg) == nil)
    }

    /// The engine stays metric; an engine-suggested load is shown on the 2.5 lb grid for imperial users.
    @Test func imperialLoadIncreaseRoundsUpToTwoAndAHalfPounds() {
        // 60 lb dumbbell (27.216 kg) → engine 27.5 kg = 60.6 lb. Nearest 2.5 lb would be 60 (the current
        // weight), so an increase rounds up to the next 2.5 lb step: 62.5 lb.
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 27.5, reps: [6, 6, 6]), units: lb) == "Next: 62.5 lb · 3 × 6")
        // 225 lb bench (102.058 kg) → engine 105 kg = 231.5 lb → 232.5 lb.
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 105, reps: [6]), units: lb) == "Next: 232.5 lb · 1 × 6")
        // Exactly on the grid stays put: 102.058 kg = 225 lb.
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 102.058, reps: [6]), units: lb) == "Next: 225 lb · 1 × 6")
    }
    @Test func imperialFixedStepsRoundToNearestTwoAndAHalfPounds() {
        // 25 lb added (11.34 kg) + 2.5 kg = 13.84 kg = 30.5 lb → 30 lb.
        #expect(NextTargetFormatter.text(target(.increaseLoad, added: 13.84, reps: [6]), units: lb) == "Next: BW + 30 lb · 1 × 6")
        // 40 lb assist (18.144 kg) − 2.5 kg = 15.644 kg = 34.5 lb → 35 lb.
        #expect(NextTargetFormatter.text(target(.reduceAssist, assist: 15.644, reps: [6]), units: lb) == "Next: assist 35 lb · 1 × 6")
    }
    @Test func imperialLoggedLoadIsNotRounded() {
        // add_rep/repeat keep the load the user logged (226 lb with micro plates stays 226 lb).
        #expect(NextTargetFormatter.text(target(.addRep, weight: 102.512, reps: [9, 8, 8]), units: lb) == "Next: 226 lb · 9/8/8 reps")
    }
}
