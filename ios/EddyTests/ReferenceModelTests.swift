import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ReferenceModelTests {
    static let benchRow: Row = [
        "id": .string("barbell-bench-press-medium-grip"), "user_id": .null, "name": .string("Bench Press"),
        "source": .string("free-exercise-db"), "category": .string("strength"), "equipment": .array([.string("barbell")]),
        "mechanic": .string("compound"), "force": .string("push"), "level": .string("beginner"),
        "instructions": .array([.string("Lie down."), .string("Press.")]), "tracking_type": .string("weight_reps"),
        "bw_factor": .null, "eccentric_heavy": .bool(false), "straight_arm": .bool(false),
        "muscles": .array([.object(["muscle_id": .string("chest"), "role": .string("primary")]),
                           .object(["muscle_id": .string("triceps"), "role": .string("secondary")])]),
        "media": .array([.object(["kind": .string("image"), "url": .string("https://example.com/0.jpg")])]),
        "aliases": .array([.string("bench press (barbell)")]), "ref_version": .number(3),
        "created_at": .string("2026-09-30T00:00:00.000Z"), "updated_at": .string("2026-09-30T00:00:00.000Z"),
        "deleted_at": .null,
    ]

    @Test func upsertsReferenceExercises() throws {
        let context = try makeContext()
        try Exercise.upsertReference(rows: [Self.benchRow], in: context)
        var renamed = Self.benchRow
        renamed["name"] = .string("Barbell Bench Press")
        try Exercise.upsertReference(rows: [renamed], in: context)
        try context.save()

        let all = try context.fetch(FetchDescriptor<Exercise>())
        #expect(all.count == 1)
        let e = try #require(all.first)
        #expect(e.name == "Barbell Bench Press")
        #expect(e.userId == nil)
        #expect(e.isCustom == false)
        #expect(e.tracking == .weightReps)
        #expect(e.primaryMuscleIds == ["chest"])
        #expect(e.secondaryMuscleIds == ["triceps"])
        #expect(e.instructions == ["Lie down.", "Press."])
        #expect(e.media.first?.kind == .image)
        #expect(e.equipment == ["barbell"])
        #expect(e.needsSync == false)
        #expect(e.refVersion == 3)
    }

    @Test func toleratesStringInstructionsAndEncodedJSONColumns() throws {
        let context = try makeContext()
        var row = Self.benchRow
        row["instructions"] = .string("Step one\nStep two")
        row["muscles"] = .string(#"[{"muscle_id":"chest","role":"primary"}]"#)
        row["equipment"] = .string("body only")                  // legacy free-exercise-db scalar
        try Exercise.upsertReference(rows: [row], in: context)
        let e = try #require(try Exercise.find(id: "barbell-bench-press-medium-grip", in: context))
        #expect(e.instructions == ["Step one", "Step two"])
        #expect(e.primaryMuscleIds == ["chest"])
        #expect(e.equipment == [])
    }

    @Test func customExerciseRowRoundTrips() throws {
        let context = try makeContext()
        let id = UUIDv7.string()
        let e = Exercise(id: id, userId: "0192a000-0000-7000-8000-00000000000a", name: "Ring Row",
                         category: .calisthenics, equipment: ["rings"], trackingType: .bodyweightReps, bwFactor: 0.6,
                         muscles: [ExerciseMuscle(muscleId: "lats", role: .primary)], createdAt: t0, updatedAt: t0)
        context.insert(e)
        let row = e.toRow()
        #expect(row["id"] == .string(id))
        #expect(row["tracking_type"] == .string("bodyweight_reps"))
        #expect(row["equipment"] == .array([.string("rings")]))
        #expect(row["muscles"] == .array([.object(["muscle_id": .string("lats"), "role": .string("primary")])]))
        #expect(row["eccentric_heavy"] == .bool(false))
        #expect(row["updated_at"] == .string("2026-09-30T10:00:00.000Z"))
        #expect(row["deleted_at"] == .null)

        let other = try makeContext()
        var pulled = row
        pulled["user_id"] = .string("0192a000-0000-7000-8000-00000000000a")
        pulled["server_seq"] = .number(42)
        try Exercise.apply(row: pulled, in: other)
        let copy = try #require(try Exercise.find(id: id, in: other))
        #expect(copy.name == "Ring Row")
        #expect(copy.bwFactor == 0.6)
        #expect(copy.serverSeq == 42)
        #expect(copy.needsSync == false)
        #expect(copy.isCustom)
    }

    @Test func upsertsMuscles() throws {
        let context = try makeContext()
        let row: Row = ["id": .string("chest"), "name": .string("Chest"), "region": .string("upper"),
                        "musclemap_ids": .array([.string("chest-left"), .string("chest-right")]),
                        "tau_h": .number(30), "capacity_c": .number(8), "weekly_target_min": .number(10),
                        "weekly_target_max": .number(20), "ref_version": .number(1)]
        try Muscle.upsert(rows: [row, row], in: context)
        let all = try context.fetch(FetchDescriptor<Muscle>())
        #expect(all.count == 1)
        #expect(all.first?.musclemapIds == ["chest-left", "chest-right"])
    }
}
