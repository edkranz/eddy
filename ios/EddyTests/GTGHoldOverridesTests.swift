import Foundation
import Testing
@testable import Eddy

@Suite struct GTGHoldOverridesTests {
    let tz = GTGTestSupport.sydney
    let id = UUID()

    func defaults() -> UserDefaults {
        UserDefaults(suiteName: "GTGHoldOverridesTests-" + UUID().uuidString)!
    }

    @Test func ignoredOnlyForTheDayItWasSetFor() {
        let d = defaults()
        GTGHoldOverrides.ignore(id, day: "2026-10-05", defaults: d)
        #expect(GTGHoldOverrides.isIgnored(id, day: "2026-10-05", defaults: d))
        #expect(!GTGHoldOverrides.isIgnored(id, day: "2026-10-06", defaults: d))
        #expect(!GTGHoldOverrides.isIgnored(UUID(), day: "2026-10-05", defaults: d))
    }

    @Test func ignoredUntilIsTheNextLocalMidnight() {
        let d = defaults()
        let now = GTGTestSupport.utc("2026-10-04T21:00:00Z")   // Mon 5 Oct 08:00 AEDT
        #expect(GTGHoldOverrides.ignoredUntil(programIds: [id], now: now, timeZone: tz, defaults: d).isEmpty)
        GTGHoldOverrides.ignore(id, day: "2026-10-05", defaults: d)
        let until = GTGHoldOverrides.ignoredUntil(programIds: [id], now: now, timeZone: tz, defaults: d)
        #expect(until[id] == GTGTestSupport.utc("2026-10-05T13:00:00Z"))
        // The next day the stored choice no longer applies.
        #expect(GTGHoldOverrides.ignoredUntil(programIds: [id], now: now.addingTimeInterval(86_400), timeZone: tz,
                                              defaults: d).isEmpty)
    }
}
