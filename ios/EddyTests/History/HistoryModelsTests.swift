import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct HistoryModelsTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(
            for: BodyMeasurement.self, ProgressPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private let fixedID = UUID(uuidString: "0192F0C0-0000-7000-8000-000000000001")!
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func row(updatedAt: Date, value: Double = 82.5) -> [String: JSONValue] {
        [
            "id": .string("0192f0c0-0000-7000-8000-000000000001"), "kind": .string("waist"), "value": .number(value),
            "unit": .string("cm"), "source": .string("manual"), "at": RowField.iso(t0),
            "created_at": RowField.iso(t0), "updated_at": RowField.iso(updatedAt), "deleted_at": .null,
            "server_seq": .number(42),
        ]
    }

    @Test func bodyMeasurementRowIsSnakeCaseAndMetric() {
        let m = BodyMeasurement(id: fixedID, kind: "waist", value: 82.5, unit: "cm", at: t0, now: t0)
        let row = m.toRow()
        #expect(RowField.string(row, "id") == "0192f0c0-0000-7000-8000-000000000001")
        #expect(RowField.string(row, "kind") == "waist")
        #expect(RowField.double(row, "value") == 82.5)
        #expect(RowField.string(row, "unit") == "cm")
        #expect(RowField.string(row, "source") == "manual")
        #expect(RowField.date(row, "at") == t0)
        #expect(RowField.string(row, "updated_at") == "2026-09-21T14:13:20.000Z")
        #expect(row["deleted_at"] != nil && RowField.string(row, "deleted_at") == nil)
    }

    @Test func applyInsertsAPulledRowAsClean() throws {
        try BodyMeasurement.apply(row: row(updatedAt: t0), in: context)
        let all = try context.fetch(FetchDescriptor<BodyMeasurement>())
        #expect(all.count == 1)
        #expect(all.first?.value == 82.5)
        #expect(all.first?.serverSeq == 42)
        #expect(all.first?.needsSync == false)
    }

    @Test func applyKeepsANewerUnsyncedLocalEdit() throws {
        let local = BodyMeasurement(id: fixedID, kind: "waist", value: 80, unit: "cm", at: t0, now: t0.addingTimeInterval(60))
        context.insert(local)
        try BodyMeasurement.apply(row: row(updatedAt: t0, value: 90), in: context)
        #expect(local.value == 80)
        #expect(local.needsSync)
    }

    @Test func applyOverwritesAnOlderLocalEdit() throws {
        let local = BodyMeasurement(id: fixedID, kind: "waist", value: 80, unit: "cm", at: t0, now: t0)
        context.insert(local)
        try BodyMeasurement.apply(row: row(updatedAt: t0.addingTimeInterval(60), value: 90), in: context)
        #expect(local.value == 90)
        #expect(local.needsSync == false)
    }

    @Test func applyRejectsARowWithoutAnID() {
        var bad = row(updatedAt: t0)
        bad["id"] = .null
        #expect(throws: RowFieldError.missing("id")) { try BodyMeasurement.apply(row: bad, in: context) }
    }

    @Test func pulledPhotoWithAKeyIsMarkedUploaded() throws {
        try ProgressPhoto.apply(row: [
            "id": .string("0192f0c0-0000-7000-8000-000000000002"), "r2_key": .string("photos/u/x.jpg"),
            "pose": .string("front"), "at": RowField.iso(t0), "created_at": RowField.iso(t0),
            "updated_at": RowField.iso(t0), "deleted_at": .null, "server_seq": .number(7),
        ], in: context)
        let photo = try #require(try context.fetch(FetchDescriptor<ProgressPhoto>()).first)
        #expect(photo.isUploaded)
        #expect(photo.r2Key == "photos/u/x.jpg")
        #expect(RowField.string(photo.toRow(), "r2_key") == "photos/u/x.jpg")
    }

    @Test func newLocalPhotoIsNotUploadedAndNotQueuedForSync() {
        let photo = ProgressPhoto(id: fixedID, r2Key: "", pose: "side", at: t0)
        #expect(photo.isUploaded == false)
        #expect(photo.needsSync == false)
    }

    @Test func registryIncludesM2Tables() {
        let names = SyncRegistry.types.map { $0.tableName }
        #expect(names.contains("body_measurements"))
        #expect(names.contains("progress_photos"))
    }

    @Test func signOutWipeRemovesMeasurementsAndPhotos() throws {
        let context = try makeContext()
        context.insert(BodyMeasurement(id: UUIDv7.make(), kind: "weight", value: 80, unit: "kg", at: t0))
        context.insert(ProgressPhoto(id: UUIDv7.make(), r2Key: "photos/u/x.jpg", pose: "front", at: t0))
        try context.save()
        try LocalStore.wipeUserData(context)
        #expect(try context.fetch(FetchDescriptor<BodyMeasurement>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ProgressPhoto>()).isEmpty)
    }
}
