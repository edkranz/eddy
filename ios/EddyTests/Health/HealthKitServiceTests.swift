import HealthKit
import Testing
@testable import Eddy

@Suite struct HealthKitServiceTests {
    @Test func readsEverythingTheImporterNeeds() {
        let read = HealthKitService.readTypes
        #expect(read.contains(HKObjectType.workoutType()))
        #expect(read.contains(HKSeriesType.workoutRoute()))
        #expect(read.contains(HKQuantityType(.heartRate)))
        #expect(read.contains(HKQuantityType(.restingHeartRate)))
        #expect(read.contains(HKQuantityType(.bodyMass)))
        #expect(read.contains(HKCharacteristicType(.dateOfBirth)))
        #expect(read.contains(HKCharacteristicType(.biologicalSex)))
    }

    @Test func writesWorkoutsButNeverBodyMass() {
        let share = HealthKitService.shareTypes
        #expect(share.contains(HKObjectType.workoutType()))
        #expect(!share.contains(HKQuantityType(.bodyMass)))
    }

    /// Battery: workouts and weigh-ins wake the app at most hourly.
    @Test func backgroundDeliveryIsHourly() {
        let deliveries = HealthKitService.backgroundDeliveries
        #expect(deliveries.map(\.type) == [HKObjectType.workoutType(), HKQuantityType(.bodyMass)])
        #expect(deliveries.allSatisfy { $0.frequency == .hourly })
    }

    @Test func anchorDecodingIsTolerant() {
        #expect(HealthKitService.decodeAnchor(nil) == nil)
        #expect(HealthKitService.decodeAnchor(Data([0x01, 0x02, 0x03])) == nil)
    }

    @Test func healthDataIsAvailableOnTheSimulator() {
        #expect(HealthKitService.shared.isAvailable)
    }
}
