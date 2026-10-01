import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct PlannedWorkoutSyncTests {
    let context: ModelContext

    init() throws {
        context = ModelContext(try EddySchema.makeContainer(inMemory: true))
    }

    static let docJSON = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_min":6,"reps_max":10,"rir_target":2}]}]}]}"#
    static let warningsJSON = #"[{"code":"under_recovered","muscle_id":"chest","message":"chest projected 70% recovered"}]"#
    static let profileId = "0192aaaa-0000-7000-8000-000000000001"

    static func json(_ s: String) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: Data(s.utf8))) ?? .null
    }

    func row(id: UUID, updatedAt: String, status: String = "planned", deletedAt: String? = nil) -> Row {
        [
            "id": .string(id.uuidString.lowercased()),
            "date": .string("2026-10-01"),
            "name": .string("Push A"),
            "status": .string(status),
            "created_by": .string("claude"),
            "rationale": .string("Chest is fresh."),
            "equipment_profile_id": .string(Self.profileId),
            "variant_group": .string("2026-10-01"),
            "doc": Self.json(Self.docJSON),
            "engine_warnings": Self.json(Self.warningsJSON),
            "created_at": .string("2026-09-30T20:00:00.000Z"),
            "updated_at": .string(updatedAt),
            "deleted_at": .from(deletedAt),
            "server_seq": .number(42),
        ]
    }

    func fetchAll() throws -> [PlannedWorkout] { try context.fetch(FetchDescriptor<PlannedWorkout>()) }

    @Test func appliesAServerRow() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z"), in: context)
        let plan = try #require(try fetchAll().first)
        #expect(plan.id == id)
        #expect(plan.name == "Push A")
        #expect(plan.statusValue == .planned)
        #expect(plan.createdBy == "claude")
        #expect(plan.rationale == "Chest is fresh.")
        #expect(plan.equipmentProfileId == UUID(uuidString: Self.profileId))
        #expect(plan.variantGroup == "2026-10-01")
        #expect(plan.serverSeq == 42)
        #expect(plan.needsSync == false)
        #expect(plan.warnings == [PlanWarning(code: "under_recovered", muscleId: "chest", exerciseId: nil, message: "chest projected 70% recovered")])
        #expect(plan.templateDoc?.blocks.first?.items.first?.exerciseId == "t-bench")
    }

    @Test func updatesFromANewerRowButKeepsNewerLocalEdits() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z"), in: context)
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T22:00:00.000Z", status: "skipped"), in: context)
        #expect(try fetchAll().first?.statusValue == .skipped)

        let plan = try #require(try fetchAll().first)
        plan.statusValue = .started
        plan.touch(at: ISO8601.date(from: "2026-09-30T23:00:00.000Z")!)
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T22:30:00.000Z", status: "planned"), in: context)
        #expect(plan.statusValue == .started)
        #expect(plan.needsSync)
        #expect(try fetchAll().count == 1)
    }

    @Test func appliesTombstones() throws {
        let id = UUID()
        try PlannedWorkout.apply(row: row(id: id, updatedAt: "2026-09-30T21:00:00.000Z", deletedAt: "2026-09-30T21:00:00.000Z"), in: context)
        #expect(try fetchAll().first?.deletedAt != nil)
    }

    @Test func roundTripsThroughToRow() throws {
        let id = UUID()
        let original = row(id: id, updatedAt: "2026-09-30T21:00:00.000Z")
        try PlannedWorkout.apply(row: original, in: context)
        let out = try #require(try fetchAll().first).toRow()
        for key in ["id", "date", "name", "status", "created_by", "rationale", "equipment_profile_id", "variant_group", "doc", "engine_warnings", "created_at", "updated_at", "deleted_at"] {
            #expect(out[key] == original[key], "\(key)")
        }
    }

    @Test func rejectsRowsWithoutId() {
        var bad = row(id: UUID(), updatedAt: "2026-09-30T21:00:00.000Z")
        bad["id"] = .null
        #expect(throws: RowError.missing("id")) { try PlannedWorkout.apply(row: bad, in: context) }
    }

    @Test func isRegisteredForSyncAndWipedOnSignOut() throws {
        #expect(SyncRegistry.type(forTable: "planned_workouts") == PlannedWorkout.self)
        #expect(PlannedWorkout.tableName == "planned_workouts")
        let plan = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Local", docData: Data(Self.docJSON.utf8))
        plan.touch()
        context.insert(plan)
        try context.save()
        #expect(try PlannedWorkout.fetchDirty(in: context).count == 1)
        try LocalStore.wipeUserData(context)
        #expect(try fetchAll().isEmpty)
    }
}
