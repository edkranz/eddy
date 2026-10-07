import Testing
@testable import Eddy

/// Finish asks first only when something would be lost: an unticked set (dropped at finish), or a workout with no
/// sets at all.
@Suite struct FinishCheckTests {
    @Test func everySetTickedFinishesAtOnce() {
        #expect(FinishCheck.decide(totalSets: 5, completedSets: 5) == .finishNow)
    }

    @Test func untickedSetsAreCountedInTheQuestion() {
        #expect(FinishCheck.decide(totalSets: 5, completedSets: 3)
                == .confirm(message: "2 sets aren't ticked. Unticked sets are discarded."))
        #expect(FinishCheck.decide(totalSets: 3, completedSets: 2)
                == .confirm(message: "1 set isn't ticked. Unticked sets are discarded."))
        #expect(FinishCheck.decide(totalSets: 3, completedSets: 0)
                == .confirm(message: "3 sets aren't ticked. Unticked sets are discarded."))
    }

    @Test func aWorkoutWithNoSetsStillAsks() {
        #expect(FinishCheck.decide(totalSets: 0, completedSets: 0)
                == .confirm(message: "This workout has no sets. It's saved without any."))
    }
}
