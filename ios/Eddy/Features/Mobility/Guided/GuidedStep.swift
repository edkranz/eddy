import Foundation

/// What the guided player needs to know about an exercise (decoupled from SwiftData).
struct GuidedExerciseInfo: Equatable, Sendable {
    let name: String
    let category: String
    let trackingType: String
}

enum GuidedSide: String, Equatable, Sendable {
    case left, right
}

/// One timed segment of a guided routine.
struct GuidedStep: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case prepare       // "Get ready" before the first exercise
        case work          // a hold or timed drill; the only kind that is logged
        case switchSides   // between left and right of a per-side set
        case transition    // rest between sets or exercises; points at what comes next
    }

    let kind: Kind
    let durationS: Int
    /// Flat index of the TemplateItem across all blocks (non-guidable items still count).
    let itemIndex: Int
    let setIndex: Int
    let side: GuidedSide?
    let exerciseId: String
    let exerciseName: String
    let trackingType: String
    let targetReps: Int?
    /// For prepare/transition/switch: the exercise coming up.
    let nextName: String?
    let setCount: Int
}
