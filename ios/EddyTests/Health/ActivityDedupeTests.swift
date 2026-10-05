import Foundation
import SwiftData
import Testing
@testable import Eddy

/// v1.1 §2: the importer sends HealthKit source/device `meta` so the server can rank sources; the server's
/// `duplicate_of` hides a row in History unless "Show duplicates" is on.
@MainActor
@Suite struct ActivityDedupeTests {
    let container: ModelContainer
    let defaults = HealthTestSupport.defaults()
    let fake = FakeHealthService()
    init() throws { container = try HealthTestSupport.container() }
    var context: ModelContext { container.mainContext }

    static let strava = ActivityMeta(sourceBundleId: "com.strava.stravaride", sourceName: "Strava",
                                     deviceName: nil, deviceModel: nil, productType: "iPhone17,1")

    @Test func metaEncodesOnlyKnownFields() {
        #expect(Self.strava.jsonValue == .object([
            "source_bundle_id": .string("com.strava.stravaride"), "source_name": .string("Strava"),
            "product_type": .string("iPhone17,1"),
        ]))
        let watch = ActivityMeta(sourceBundleId: "com.apple.health.81E2", sourceName: "Ed's Apple Watch",
                                 deviceName: "Apple Watch", deviceModel: "Watch", productType: "Watch7,9")
        #expect(watch.jsonValue == .object([
            "source_bundle_id": .string("com.apple.health.81E2"), "source_name": .string("Ed's Apple Watch"),
            "device_name": .string("Apple Watch"), "device_model": .string("Watch"), "product_type": .string("Watch7,9"),
        ]))
    }

    /// Strava's Health write-back is the only copy of Strava-recorded activities, so it is imported with its meta.
    @Test func importsStravaWorkoutsWithMeta() async throws {
        var run = HealthWorkout.sampleRun
        run.meta = Self.strava
        fake.workoutBatches = [HealthWorkoutBatch(added: [run], deleted: [], newAnchor: Data([1]))]
        let result = try await HealthImporter(service: fake, context: context, defaults: defaults).importWorkouts()
        #expect(result.added == 1)
        let a = try #require(try context.fetch(FetchDescriptor<ImportedActivity>()).first)
        #expect(a.toRow()["meta"] == Self.strava.jsonValue)
    }

    @Test func laterDeliveryUpdatesMeta() async throws {
        fake.workoutBatches = [
            HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1])),
        ]
        let importer = HealthImporter(service: fake, context: context, defaults: defaults)
        _ = try await importer.importWorkouts()
        var run = HealthWorkout.sampleRun
        run.meta = Self.strava
        fake.workoutBatches = [HealthWorkoutBatch(added: [run], deleted: [], newAnchor: Data([2]))]
        #expect(try await importer.importWorkouts().updated == 1)
        let a = try #require(try context.fetch(FetchDescriptor<ImportedActivity>()).first)
        #expect(a.toRow()["meta"] == Self.strava.jsonValue)
    }

    @Test func pullReadsDuplicateOfAndKeepsMetaButNeverPushesDuplicateOf() throws {
        let id = UUIDv7.make()
        let winner = UUIDv7.make().wireString
        let meta: JSONValue = .object(["source_bundle_id": .string("com.hevy"), "extra": .number(1)])
        let row: Row = [
            "id": .string(id.wireString), "hk_uuid": .string("hk-1"), "type": .string("other"),
            "started_at": .string("2026-09-29T20:00:00.000Z"), "ended_at": .string("2026-09-29T20:50:00.000Z"),
            "intensity_override": .null, "meta": meta, "duplicate_of": .string(winner),
            "created_at": .string("2026-09-29T21:00:00.000Z"), "updated_at": .string("2026-09-29T21:00:00.000Z"),
            "deleted_at": .null, "server_seq": .number(9),
        ]
        try ImportedActivity.apply(row: row, in: context)
        let a = try #require(try ImportedActivity.find(id: id, in: context))
        #expect(a.duplicateOf == winner)
        #expect(a.isDuplicate)
        let out = a.toRow()
        #expect(out["meta"] == meta)
        #expect(out["duplicate_of"] == nil)

        var released = row
        released["duplicate_of"] = .null
        released["server_seq"] = .number(10)
        try ImportedActivity.apply(row: released, in: context)
        #expect(a.duplicateOf == nil)
    }

    @Test func historyHidesDuplicatesUnlessAsked() {
        let kept = ImportedActivity(hkUuid: "a", type: "run", startedAt: .now, endedAt: .now)
        let hidden = ImportedActivity(hkUuid: "b", type: "run", startedAt: .now, endedAt: .now)
        hidden.duplicateOf = kept.id.wireString
        #expect(ImportedActivity.listed([kept, hidden], showDuplicates: false).map(\.hkUuid) == ["a"])
        #expect(ImportedActivity.listed([kept, hidden], showDuplicates: true).map(\.hkUuid) == ["a", "b"])
    }
}
