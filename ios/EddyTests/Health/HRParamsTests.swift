import Foundation
import Testing
@testable import Eddy

@Suite struct HRParamsTests {
    let now = ISO8601DateFormatter().date(from: "2026-09-30T08:00:00Z")!

    @Test func estimatesMaxFromAge() {
        // 2026 - 1990 = 36; 208 - 0.7 x 36 = 182.8
        #expect(abs(HRParams.estimatedMax(birthYear: 1990, now: now)! - 182.8) < 1e-9)
        #expect(HRParams.estimatedMaxPrompt(birthYear: 1990, now: now) == "Auto: 183")
    }

    @Test func needsAPlausibleBirthYear() {
        #expect(HRParams.estimatedMax(birthYear: nil, now: now) == nil)
        #expect(HRParams.estimatedMax(birthYear: 2024, now: now) == nil)
        #expect(HRParams.estimatedMaxPrompt(birthYear: nil, now: now) == "Set birth year")
    }

    @Test func acceptsOnlyPlausibleEntries() {
        #expect(HRParams.plausibleRest(52) == 52)
        #expect(HRParams.plausibleRest(nil) == nil)
        #expect(HRParams.plausibleRest(5) == nil)
        #expect(HRParams.plausibleRest(160) == nil)
        #expect(HRParams.plausibleMax(188) == 188)
        #expect(HRParams.plausibleMax(1880) == nil)
        #expect(HRParams.plausibleBirthYear(1990, now: now) == 1990)
        #expect(HRParams.plausibleBirthYear(90, now: now) == nil)
        #expect(HRParams.plausibleBirthYear(2030, now: now) == nil)
    }
}
