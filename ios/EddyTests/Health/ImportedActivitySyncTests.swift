import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct ImportedActivitySyncTests {
    let container: ModelContainer
    init() throws { container = try HealthTestSupport.container() }
    var context: ModelContext { container.mainContext }

    static let serverId = UUID(uuidString: "0192F000-0000-7000-8000-000000000001")!
    static let hk = "6f9619ff-8b86-d011-b42d-00c04fc964ff"

    func row(updatedAt: String = "2026-09-30T01:00:00.000Z", override: JSONValue = .null) -> [String: JSONValue] {
        [
            "id": .string(Self.serverId.uuidString.lowercased()), "hk_uuid": .string(Self.hk), "type": .string("run"),
            "started_at": .string("2026-09-29T20:00:00.000Z"), "ended_at": .string("2026-09-29T20:50:00.000Z"),
            "distance_m": .number(10000), "hr_avg": .number(165), "hr_max": .number(182), "ascent_m": .number(120),
            "descent_m": .null, "intensity_override": override,
            "created_at": .string("2026-09-29T21:00:00.000Z"), "updated_at": .string(updatedAt),
            "deleted_at": .null, "server_seq": .number(7),
        ]
    }

    func all() throws -> [ImportedActivity] { try context.fetch(FetchDescriptor<ImportedActivity>()) }

    @Test func applyInsertsAndToRowRoundTrips() throws {
        try ImportedActivity.apply(row: row(), in: context)
        let a = try #require(try all().first)
        #expect(a.id == Self.serverId)
        #expect(a.hkUuid == Self.hk)
        #expect(a.type == "run")
        #expect(a.distanceM == 10000)
        #expect(a.descentM == nil)
        #expect(a.serverSeq == 7)
        #expect(a.needsSync == false)
        #expect(a.duration == 3000)

        let out = a.toRow()
        #expect(ImportedActivity.tableName == "activities")
        #expect(out["id"] == .string(Self.serverId.uuidString.lowercased()))
        #expect(out["started_at"] == .string("2026-09-29T20:00:00.000Z"))
        #expect(out["hr_avg"] == .number(165))
        #expect(out["descent_m"] == .null)
        #expect(out["intensity_override"] == .null)
        #expect(out["deleted_at"] == .null)
    }

    @Test func applySkipsOlderRowWhenLocalIsDirty() throws {
        try ImportedActivity.apply(row: row(), in: context)
        let a = try #require(try all().first)
        a.setIntensityOverride(.hard)
        try ImportedActivity.apply(row: row(updatedAt: "2020-01-01T00:00:00.000Z"), in: context)
        #expect(a.intensityOverride == "hard")
        #expect(a.needsSync)
    }

    @Test func applyMergesLocalDuplicateByHealthKitUUID() throws {
        let local = ImportedActivity(
            id: UUID(), hkUuid: Self.hk, type: "run",
            startedAt: Date(timeIntervalSince1970: 1_790_000_000), endedAt: Date(timeIntervalSince1970: 1_790_003_000),
            intensityOverride: "light"
        )
        context.insert(local)
        // The server rejected the local copy as a duplicate on push; that rejection must not linger in Settings.
        context.insert(RejectedChange(table: "activities", rowId: local.syncId, reason: "duplicate: hk_uuid already used by x"))
        try ImportedActivity.apply(row: row(), in: context)

        #expect(local.deletedAt != nil)
        #expect(local.needsSync == false)
        let server = try #require(try all().first(where: { $0.id == Self.serverId }))
        #expect(server.intensityOverride == "light")
        #expect(server.needsSync)
        #expect(try RejectedChange.find(table: "activities", id: local.syncId, in: context) == nil)
    }

    @Test func setIntensityOverrideTouchesOnlyOnChange() throws {
        try ImportedActivity.apply(row: row(), in: context)
        let a = try #require(try all().first)
        a.setIntensityOverride(.moderate)
        #expect(a.intensity == .moderate)
        #expect(a.needsSync)
        a.needsSync = false
        a.setIntensityOverride(.moderate)
        #expect(a.needsSync == false)
        a.setIntensityOverride(nil)
        #expect(a.intensityOverride == nil)
        #expect(a.needsSync)
    }

    @Test func dirtyRowsAreFetchedAndSignOutWipesThem() throws {
        context.insert(ImportedActivity(id: UUIDv7.make(), hkUuid: "hk-1", type: "walk", startedAt: .now, endedAt: .now))
        try context.save()
        #expect(try ImportedActivity.fetchDirty(in: context).count == 1)
        #expect(SyncRegistry.type(forTable: "activities") == ImportedActivity.self)
        try LocalStore.wipeUserData(context)
        #expect(try all().isEmpty)
    }
}
