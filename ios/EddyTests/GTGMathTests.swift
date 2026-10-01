import Foundation
import Testing
@testable import Eddy

@Suite struct GTGMathTests {
    @Test(arguments: [(0, 1), (1, 1), (2, 1), (3, 2), (5, 3), (11, 6), (12, 6), (20, 10)])
    func suggestedRepsIsHalfMaxRoundedAtLeastOne(max: Int, expected: Int) {
        #expect(GTGMath.suggestedRepsPerSet(max: max) == expected)
    }

    @Test func pendingSuggestionRules() {
        let tested = Date(timeIntervalSince1970: 1_000)
        #expect(GTGMath.pendingSuggestion(currentMax: 12, maxTestedAt: tested, repsPerSet: 5, handledAt: nil) == 6)
        #expect(GTGMath.pendingSuggestion(currentMax: 12, maxTestedAt: tested, repsPerSet: 6, handledAt: nil) == nil)
        #expect(GTGMath.pendingSuggestion(currentMax: 12, maxTestedAt: tested, repsPerSet: 5, handledAt: tested) == nil)
        #expect(GTGMath.pendingSuggestion(currentMax: 12, maxTestedAt: tested, repsPerSet: 5,
                                          handledAt: tested.addingTimeInterval(-1)) == 6)
        #expect(GTGMath.pendingSuggestion(currentMax: nil, maxTestedAt: nil, repsPerSet: 5, handledAt: nil) == nil)
    }

    @Test func ledgerRoundTrips() throws {
        let defaults = try #require(UserDefaults(suiteName: "GTGMathTests"))
        defaults.removePersistentDomain(forName: "GTGMathTests")
        let id = UUID()
        #expect(GTGSuggestionLedger.handledAt(id, defaults: defaults) == nil)
        let at = Date(timeIntervalSince1970: 5_000)
        GTGSuggestionLedger.markHandled(id, at: at, defaults: defaults)
        #expect(GTGSuggestionLedger.handledAt(id, defaults: defaults) == at)
    }
}
