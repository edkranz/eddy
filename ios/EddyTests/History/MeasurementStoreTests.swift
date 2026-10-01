import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct MeasurementStoreTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws { container = try HistoryFixtures.container() }

    @Test func storesImperialInputAsMetric() throws {
        let weight = try MeasurementStore.add(kind: .weight, text: "180", imperial: true, at: .now, in: context)
        #expect(abs(weight.value - 81.6466266) < 1e-6)
        #expect(weight.unit == "kg")
        #expect(weight.needsSync)
        let waist = try MeasurementStore.add(kind: .waist, text: "32", imperial: true, at: .now, in: context)
        #expect(abs(waist.value - 81.28) < 1e-9)
        #expect(waist.unit == "cm")
        let fat = try MeasurementStore.add(kind: .bodyFat, text: "18,5", imperial: true, at: .now, in: context)
        #expect(fat.value == 18.5)
        #expect(fat.unit == "%")
    }

    @Test func rejectsGarbageAndImplausibleValuesWithoutSaving() throws {
        #expect(throws: MeasurementError.invalidNumber) {
            try MeasurementStore.add(kind: .weight, text: "abc", imperial: false, at: .now, in: context)
        }
        #expect(throws: MeasurementError.implausible) {
            try MeasurementStore.add(kind: .weight, text: "8000", imperial: false, at: .now, in: context)
        }
        #expect(throws: MeasurementError.implausible) {
            try MeasurementStore.add(kind: .waist, text: "-3", imperial: false, at: .now, in: context)
        }
        #expect(try context.fetch(FetchDescriptor<BodyMeasurement>()).isEmpty)
    }

    @Test func seriesIsLiveEntriesOfOneKindInTimeOrder() throws {
        let later = try MeasurementStore.add(kind: .weight, text: "82", imperial: false, at: try HistoryFixtures.date("2026-09-05T00:00:00.000Z"), in: context)
        _ = try MeasurementStore.add(kind: .weight, text: "80", imperial: false, at: try HistoryFixtures.date("2026-08-01T00:00:00.000Z"), in: context)
        let gone = try MeasurementStore.add(kind: .weight, text: "90", imperial: false, at: try HistoryFixtures.date("2026-08-15T00:00:00.000Z"), in: context)
        _ = try MeasurementStore.add(kind: .waist, text: "80", imperial: false, at: .now, in: context)
        try MeasurementStore.delete(gone, in: context)

        #expect(gone.deletedAt != nil && gone.needsSync)
        #expect(try MeasurementStore.series(.weight, in: context).map(\.value) == [80, 82])
        #expect(try HistoryStore(context: context).bodyweights().last?.kg == later.value)
    }

    @Test func kindsMapToDimensions() {
        #expect(MeasurementKind.weight.dimension == .mass)
        #expect(MeasurementKind.bodyFat.dimension == .percent)
        #expect(MeasurementKind.bodyFat.rawValue == "body_fat")
        #expect(MeasurementKind.thigh.dimension == .length)
    }
}
