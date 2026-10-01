import Foundation
import Testing
@testable import Eddy

struct NextTargetFormatterTests {
    private let kg: (Double) -> String = { "\(NumberText.short($0)) kg" }
    private func target(_ action: TrainingState.NextTarget.Action, weight: Double? = nil, added: Double? = nil,
                        assist: Double? = nil, reps: [Int]? = nil, hold: [Double]? = nil) -> TrainingState.NextTarget {
        .init(action: action, weightKg: weight, addedKg: added, assistKg: assist, reps: reps, holdS: hold,
              repsMin: 6, repsMax: 10, rirTarget: 2)
    }

    @Test func increaseLoad() {
        #expect(NextTargetFormatter.text(target(.increaseLoad, weight: 102.5, reps: [6, 6, 6]), weight: kg) == "Next: 102.5 kg · 3 × 6")
    }
    @Test func addRepBodyweight() {
        #expect(NextTargetFormatter.text(target(.addRep, added: 0, reps: [9, 8, 8]), weight: kg) == "Next: bodyweight · 9/8/8 reps")
    }
    @Test func weightedAndAssisted() {
        #expect(NextTargetFormatter.text(target(.increaseLoad, added: 12.5, reps: [6, 6]), weight: kg) == "Next: BW + 12.5 kg · 2 × 6")
        #expect(NextTargetFormatter.text(target(.reduceAssist, added: 0, assist: 11.5, reps: [6, 6, 6]), weight: kg) == "Next: assist 11.5 kg · 3 × 6")
    }
    @Test func repeatHoldAndProgression() {
        #expect(NextTargetFormatter.text(target(.repeatSame, weight: 100, reps: [12, 12, 12]), weight: kg) == "Next: 100 kg · 3 × 12 at RIR 2")
        #expect(NextTargetFormatter.text(target(.addHold, hold: [40, 35, 32]), weight: kg) == "Next: holds 40/35/32 s")
        #expect(NextTargetFormatter.text(target(.nextProgression, hold: [30]), weight: kg) == "Next: move to the harder progression")
    }
    @Test func unknownOrEmptyGivesNil() {
        #expect(NextTargetFormatter.text(target(.unknown), weight: kg) == nil)
        #expect(NextTargetFormatter.text(target(.addRep, weight: 100, reps: []), weight: kg) == nil)
    }
}
