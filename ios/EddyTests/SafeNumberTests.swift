import Foundation
import Testing
@testable import Eddy

/// `Int(Double)` traps on NaN, infinity and out-of-range values, in Release too. Typed and synced numbers reach it.
@Suite @MainActor struct SafeNumberTests {
    @Test func unsafeDoublesBecomeNil() {
        #expect(Int(safely: .nan) == nil)
        #expect(Int(safely: .infinity) == nil)
        #expect(Int(safely: -.infinity) == nil)
        #expect(Int(safely: 1e19) == nil)
        #expect(Int(safely: 62.9) == 62)
        #expect(Int(safely: -3.5) == -3)
    }

    @Test func fieldsRejectWhatWouldTrap() {
        for text in ["nan", "inf", "-inf", "1e400", "9999999999999999999"] {
            #expect(NumericField.parse(text) == nil, "\(text)")
        }
        #expect(NumericField.parse("62,5") == 62.5)
        #expect(NumericField.parse(" 100 ") == 100)
    }

    @Test func formattersSurviveAbsurdDurations() {
        #expect(TimeText.short(.infinity) == "0 s")
        #expect(TimeText.short(1e30) == "0 s")
        #expect(TimeText.short(90) == "1:30")
        #expect(TimeText.duration(.nan) == "0 s")
        #expect(TimeText.clock(-.infinity) == "0:00")
        #expect(NumberText.short(.nan) == "0")
    }
}
