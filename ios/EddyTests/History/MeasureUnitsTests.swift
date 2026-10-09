import Foundation
import Testing
@testable import Eddy

struct MeasureUnitsTests {
    @Test func convertsBetweenDisplayAndStorage() {
        #expect(abs(MeasureUnits.toStorage(100, .mass, imperial: true) - 45.359237) < 1e-9)
        #expect(abs(MeasureUnits.toStorage(32, .length, imperial: true) - 81.28) < 1e-9)
        #expect(MeasureUnits.toStorage(18, .percent, imperial: true) == 18)
        #expect(MeasureUnits.toStorage(80, .mass, imperial: false) == 80)
        #expect(abs(MeasureUnits.toDisplay(45.359237, .mass, imperial: true) - 100) < 1e-9)
    }

    @Test func parsesUserInput() {
        #expect(MeasureUnits.parse("82,5") == 82.5)
        #expect(MeasureUnits.parse(" 70 ") == 70)
        #expect(MeasureUnits.parse("") == nil)
        #expect(MeasureUnits.parse("abc") == nil)
        #expect(MeasureUnits.parse("inf") == nil)
        #expect(MeasureUnits.parse("nan") == nil)
    }

    @Test func formatsWithOneDecimalAndUnits() {
        #expect(MeasureUnits.format(100, .mass, imperial: false) == "100 kg")
        #expect(MeasureUnits.format(100, .mass, imperial: true) == "220.5 lb")
        #expect(MeasureUnits.format(82.5, .length, imperial: true) == "32.5 in")
        #expect(MeasureUnits.format(18.25, .percent, imperial: false) == "18.3%")
        #expect(NumberText.short(-0.04, maxFractionDigits: 1) == "0")
    }

    @Test func rejectsImplausibleValues() {
        #expect(MeasureUnits.isPlausible(stored: 82, .mass))
        #expect(!MeasureUnits.isPlausible(stored: 8200, .mass))
        #expect(!MeasureUnits.isPlausible(stored: -3, .length))
        #expect(!MeasureUnits.isPlausible(stored: 0, .percent))
    }
}
