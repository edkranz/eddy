import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct MuscleOverrideTests {
    private func context() throws -> ModelContext {
        ModelContext(try EddySchema.makeContainer(inMemory: true))
    }
    private let id = UUID(uuidString: "0192a3b4-c5d6-7e8f-9a0b-1c2d3e4f5a6b")!

    @Test func toRowUsesSnakeCaseAndNulls() {
        let o = MuscleOverride(id: id, muscleId: "chest", tauH: 40, weeklyTargetMin: 12)
        let row = o.toRow()
        #expect(row["id"] == .string("0192a3b4-c5d6-7e8f-9a0b-1c2d3e4f5a6b"))
        #expect(row["muscle_id"] == .string("chest"))
        #expect(row["tau_h"] == .number(40))
        #expect(row["capacity_c"] == .null)
        #expect(row["weekly_target_min"] == .number(12))
        #expect(row["weekly_target_max"] == .null)
        #expect(row["deleted_at"] == .null)
        #expect(MuscleOverride.tableName == "user_muscle_overrides")
    }

    @Test func applyInsertsThenLastWriterWins() throws {
        let ctx = try context()
        var row: Row = [
            "id": .string(id.uuidString.lowercased()), "muscle_id": .string("chest"),
            "tau_h": .number(40), "capacity_c": .null, "weekly_target_min": .null, "weekly_target_max": .null,
            "created_at": .string("2026-09-30T00:00:00.000Z"), "updated_at": .string("2026-09-30T00:00:00.000Z"),
            "deleted_at": .null, "server_seq": .number(7),
        ]
        try MuscleOverride.apply(row: row, in: ctx)
        let first = try #require(try ctx.fetch(FetchDescriptor<MuscleOverride>()).first)
        #expect(first.tauH == 40)
        #expect(first.serverSeq == 7)
        #expect(first.needsSync == false)

        // Older server row does not overwrite a newer unsynced local edit.
        first.tauH = 50
        first.touch(at: ISO8601.date(from: "2026-09-30T01:00:00.000Z")!)
        row["tau_h"] = .number(20)
        row["updated_at"] = .string("2026-09-30T00:30:00.000Z")
        try MuscleOverride.apply(row: row, in: ctx)
        #expect(first.tauH == 50)

        // Newer server row (a tombstone) wins.
        row["updated_at"] = .string("2026-09-30T02:00:00.000Z")
        row["deleted_at"] = .string("2026-09-30T02:00:00.000Z")
        try MuscleOverride.apply(row: row, in: ctx)
        #expect(first.deletedAt != nil)
        #expect(first.tauH == 20)
        #expect(try ctx.fetch(FetchDescriptor<MuscleOverride>()).count == 1)
    }

    @Test func applyRejectsMalformedRow() throws {
        let ctx = try context()
        #expect(throws: RowError.missing("id")) {
            try MuscleOverride.apply(row: ["id": .string("not-a-uuid")], in: ctx)
        }
    }

    @Test func dirtyRowsAreFetchedAndSignOutWipesThem() throws {
        let ctx = try context()
        ctx.insert(MuscleOverride(muscleId: "chest", tauH: 40))
        try ctx.save()
        #expect(try MuscleOverride.fetchDirty(in: ctx).count == 1)
        #expect(SyncRegistry.type(forTable: "user_muscle_overrides") == MuscleOverride.self)
        try LocalStore.wipeUserData(ctx)
        #expect(try ctx.fetch(FetchDescriptor<MuscleOverride>()).isEmpty)
    }
}
