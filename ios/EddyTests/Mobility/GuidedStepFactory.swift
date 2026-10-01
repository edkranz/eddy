import Foundation
@testable import Eddy

enum StepFactory {
    static func prepare(_ next: String, _ d: Int = 10) -> GuidedStep {
        GuidedStep(kind: .prepare, durationS: d, itemIndex: 0, setIndex: 0, side: nil, exerciseId: "ex0", exerciseName: next,
                   trackingType: "hold", targetReps: nil, nextName: next, setCount: 1)
    }
    static func work(_ name: String, _ d: Int, side: GuidedSide? = nil, tracking: String = "hold",
                     reps: Int? = nil, item: Int = 0, set: Int = 0) -> GuidedStep {
        GuidedStep(kind: .work, durationS: d, itemIndex: item, setIndex: set, side: side, exerciseId: "ex\(item)",
                   exerciseName: name, trackingType: tracking, targetReps: reps, nextName: nil, setCount: 1)
    }
    static func switchSides(_ name: String, item: Int = 0) -> GuidedStep {
        GuidedStep(kind: .switchSides, durationS: 5, itemIndex: item, setIndex: 0, side: nil, exerciseId: "ex\(item)",
                   exerciseName: name, trackingType: "hold_per_side", targetReps: nil, nextName: name, setCount: 1)
    }
    static func transition(next: String, _ d: Int = 10, item: Int = 1) -> GuidedStep {
        GuidedStep(kind: .transition, durationS: d, itemIndex: item, setIndex: 0, side: nil, exerciseId: "ex\(item)",
                   exerciseName: next, trackingType: "hold", targetReps: nil, nextName: next, setCount: 1)
    }

    /// prepare 10 · Pigeon L 30 · switch 5 · Pigeon R 30 · rest 10 · Deep Squat 45   (total 130 s)
    static var pigeonThenSquat: [GuidedStep] {
        [prepare("Pigeon Stretch"),
         work("Pigeon Stretch", 30, side: .left, tracking: "hold_per_side"),
         switchSides("Pigeon Stretch"),
         work("Pigeon Stretch", 30, side: .right, tracking: "hold_per_side"),
         transition(next: "Deep Squat Hold"),
         work("Deep Squat Hold", 45, item: 1)]
    }
}

/// `t0` is TestSupport's fixed instant; guided-player tests only use offsets from it.
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

/// The `.log` payloads of an effect list, in order.
func logs(_ effects: [GuidedEffect]) -> [LoggedHold] {
    effects.compactMap { effect -> LoggedHold? in
        if case .log(let hold) = effect { return hold }
        return nil
    }
}
