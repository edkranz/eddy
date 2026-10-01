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

    @Test func durations() {
        #expect(UnitFormatter.duration(45) == "45s")
        #expect(UnitFormatter.duration(90) == "1:30")
        #expect(UnitFormatter.duration(3_725) == "62:05")
    }

    @Test func distances() {
        #expect(metric.distance(meters: 5200) == "5.20 km")
        #expect(imperial.distance(meters: 5200) == "3.23 mi")
    }
}
