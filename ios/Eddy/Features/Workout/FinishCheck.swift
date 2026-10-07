import Foundation

/// What the live workout's Finish does (pure, `FinishCheckTests`): finish at once when every set is ticked; otherwise
/// ask, saying how many sets are unticked, since finishing drops them. A workout with no sets asks too: finishing it
/// saves an empty workout, which is more likely a slip than a plan.
enum FinishCheck: Equatable, Sendable {
    case finishNow
    case confirm(message: String)

    static func decide(totalSets: Int, completedSets: Int) -> FinishCheck {
        guard totalSets > 0 else { return .confirm(message: "This workout has no sets. It's saved without any.") }
        let unticked = totalSets - completedSets
        guard unticked > 0 else { return .finishNow }
        let count = unticked == 1 ? "1 set isn't" : "\(unticked) sets aren't"
        return .confirm(message: "\(count) ticked. Unticked sets are discarded.")
    }
}
