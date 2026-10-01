import HealthKit
import Testing
@testable import Eddy

@Suite struct HealthMappingTests {
    @Test func mapsWorkoutTypes() {
        #expect(ImportedActivityType(hk: .running) == .run)
        #expect(ImportedActivityType(hk: .walking) == .walk)
        #expect(ImportedActivityType(hk: .hiking) == .walk)
        #expect(ImportedActivityType(hk: .cycling) == .cycle)
        #expect(ImportedActivityType(hk: .swimming) == .swim)
        #expect(ImportedActivityType(hk: .yoga) == .yoga)
        #expect(ImportedActivityType(hk: .pilates) == .flexibility)
        #expect(ImportedActivityType(hk: .flexibility) == .flexibility)
        #expect(ImportedActivityType(hk: .rowing) == .other)
    }

    @Test func skipsStrengthWorkoutsFromOtherApps() {
        #expect(ImportedActivityType(hk: .traditionalStrengthTraining) == nil)
        #expect(ImportedActivityType(hk: .functionalStrengthTraining) == nil)
        #expect(ImportedActivityType(hk: .coreTraining) == nil)
    }

    @Test func mapsEddyKindsToHealthKit() {
        #expect(EddyWorkoutKind.traditionalStrength.hkActivityType == .traditionalStrengthTraining)
        #expect(EddyWorkoutKind.functionalStrength.hkActivityType == .functionalStrengthTraining)
        #expect(EddyWorkoutKind.flexibility.hkActivityType == .flexibility)
    }
}

@Suite struct ElevationCalculatorTests {
    private func points(_ altitudes: [Double], accuracy: Double = 5) -> [AltitudePoint] {
        altitudes.map { AltitudePoint(altitude: $0, verticalAccuracy: accuracy) }
    }

    @Test func sumsClimbsAndDescentsBeyondHysteresis() throws {
        // ref 100: 101, 102 ignored; 105 (+5) up 5; 110 (+5) up 10; 104 (-6) down 6; 98 (-6) down 12; 100 (+2) ignored
        let result = try #require(ElevationCalculator.gainAndLoss(points([100, 101, 102, 105, 110, 104, 98, 100])))
        #expect(result.ascentM == 10)
        #expect(result.descentM == 12)
    }

    @Test func ignoresNoiseWithinThreeMetres() throws {
        let result = try #require(ElevationCalculator.gainAndLoss(points([50, 51, 49, 50, 52, 48])))
        #expect(result.ascentM == 0)
        #expect(result.descentM == 0)
    }

    @Test func dropsInvalidOrInaccurateAltitudes() throws {
        let noisy = [
            AltitudePoint(altitude: 100, verticalAccuracy: 4),
            AltitudePoint(altitude: 400, verticalAccuracy: -1),
            AltitudePoint(altitude: 10, verticalAccuracy: 50),
            AltitudePoint(altitude: 90, verticalAccuracy: 4),
        ]
        let result = try #require(ElevationCalculator.gainAndLoss(noisy))
        #expect(result.ascentM == 0)
        #expect(result.descentM == 10)
    }

    @Test func needsAtLeastTwoValidPoints() {
        #expect(ElevationCalculator.gainAndLoss([]) == nil)
        #expect(ElevationCalculator.gainAndLoss(points([100])) == nil)
    }
}
