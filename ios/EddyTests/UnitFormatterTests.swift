import Testing
@testable import Eddy

struct UnitFormatterTests {
    let metric = UnitFormatter(system: .metric)
    let imperial = UnitFormatter(system: .imperial)

    @Test func metricIsIdentity() {
        #expect(metric.displayWeight(62.5) == 62.5)
        #expect(metric.kg(fromInput: 62.5) == 62.5)
        #expect(metric.format(kg: 62.5) == "62.5 kg")
        #expect(metric.format(kg: 60) == "60 kg")
    }

    @Test func imperialConvertsBothWays() {
        #expect(imperial.format(kg: 100) == "220.5 lb")
        #expect(imperial.kg(fromInput: 225) == 102.058)
        #expect(imperial.inputString(kg: 45.359237) == "100")
    }

    @Test func roundTripThroughInputIsStable() {
        for lb in stride(from: 5.0, through: 500.0, by: 2.5) {
            let kg = imperial.kg(fromInput: lb)
            #expect(abs(imperial.displayWeight(kg) - lb) < 0.01)
        }
    }

    @Test func targetWeightUsesTheTwoAndAHalfPoundGrid() {
        #expect(metric.formatTarget(kg: 102.5, roundUp: true) == "102.5 kg")
        #expect(imperial.formatTarget(kg: 27.5, roundUp: true) == "62.5 lb")     // 60.63 lb
        #expect(imperial.formatTarget(kg: 27.5, roundUp: false) == "60 lb")
        #expect(imperial.formatTarget(kg: 102.058, roundUp: true) == "225 lb")   // 224.9997 lb, float noise
        #expect(imperial.formatTarget(kg: 13.84, roundUp: false) == "30 lb")
    }

    @Test func emptyInputString() {
        #expect(metric.inputString(kg: nil) == "")
    }

    @Test func distancesTrimToTwoDecimals() {
        #expect(metric.distance(meters: 5200) == "5.2 km")
        #expect(metric.distance(meters: 5250) == "5.25 km")
        #expect(metric.distance(meters: 10_000) == "10 km")
        #expect(metric.distance(meters: 1234.5) == "1.23 km")
        #expect(metric.distance(meters: 0) == "0 km")
        #expect(imperial.distance(meters: 5200) == "3.23 mi")
        #expect(imperial.distance(meters: 1609.344) == "1 mi")
        #expect(imperial.distance(meters: 8_046.72) == "5 mi")
        #expect(imperial.distance(meters: 2_414.016) == "1.5 mi")
    }

    @Test func paceIsPerTheUsersUnitRoundedDown() {
        #expect(metric.pace(secondsPerKm: 300) == "5:00/km")
        #expect(metric.pace(secondsPerKm: 308.9) == "5:08/km")
        #expect(imperial.pace(secondsPerKm: 300) == "8:02/mi")   // 482.8 s/mi
    }

    @Test func trimIsPOSIXWithOneDecimal() {
        #expect(NumberText.short(62.5, maxFractionDigits: 1) == "62.5")
        #expect(NumberText.short(62.46, maxFractionDigits: 1) == "62.5")
        #expect(NumberText.short(12_345.67, maxFractionDigits: 1) == "12345.7")
        #expect(NumberText.short(0.125, maxFractionDigits: 2) == "0.13")
    }
}
