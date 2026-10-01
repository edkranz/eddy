import Testing
@testable import Eddy

struct FuelInputTests {
    @Test func decimalInputAcceptsCommaAndDot() {
        #expect(DecimalInput.parse("12.5") == 12.5)
        #expect(DecimalInput.parse(" 12,5 ") == 12.5)
        #expect(DecimalInput.parse("") == nil)
        #expect(DecimalInput.parse("abc") == nil)
        #expect(DecimalInput.parse("-3") == nil)
        #expect(DecimalInput.format(12) == "12")
        #expect(DecimalInput.format(12.26).replacingOccurrences(of: ",", with: ".") == "12.3")
    }
}
