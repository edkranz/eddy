import Foundation
import Testing
@testable import Eddy

struct TemplateDocTests {
    static let wire = #"""
    {"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"barbell-bench-press-medium-grip","superset":"A","rest_s":120,
    "sets":[{"type":"warmup","reps_min":10,"reps_max":10,"weight_kg":40},{"type":"normal","reps_min":6,"reps_max":10,"rir_target":2}]},
    {"exercise_id":"pullups","superset":"A","sets":[{"type":"normal","reps_min":5,"reps_max":8,"added_kg":10,"assist_kg":null}]}]}]}
    """#

    @Test func decodesSnakeCaseWireFormat() throws {
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8))
        #expect(doc.v == 1)
        #expect(doc.blocks[0].kind == .main)
        let bench = doc.blocks[0].items[0]
        #expect(bench.exerciseId == "barbell-bench-press-medium-grip")
        #expect(bench.superset == "A")
        #expect(bench.restS == 120)
        #expect(bench.sets[0].type == .warmup)
        #expect(bench.sets[0].weightKg == 40)
        #expect(bench.sets[1].rirTarget == 2)
        #expect(doc.blocks[0].items[1].sets[0].addedKg == 10)
    }

    @Test func encodingOmitsNilKeys() throws {
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "plank", sets: [TemplateSet(type: .normal, holdS: 30)]),
        ])])
        let text = String(data: try JSONEncoder().encode(doc), encoding: .utf8)!
        #expect(text.contains(#""hold_s":30"#))
        #expect(text.contains(#""exercise_id":"plank""#))
        #expect(!text.contains("null"))              // zod .optional() rejects null
        #expect(!text.contains("guided"))
        #expect(!text.contains(#""id""#))            // SwiftUI identity is local only
    }

    /// The routine's default rest (`rest_s` on the doc) and the deprecated `guided` flag both round-trip.
    @Test func keepsTheDocLevelRestAndTheGuidedFlag() throws {
        let wire = #"{"v":1,"guided":true,"rest_s":45,"blocks":[{"kind":"main","items":[{"exercise_id":"plank","sets":[{"type":"normal","hold_s":30}]}]}]}"#
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(wire.utf8))
        #expect(doc.restS == 45)
        #expect(doc.guided == true)
        let text = String(data: try JSONEncoder().encode(doc), encoding: .utf8)!
        #expect(text.contains(#""rest_s":45"#))
        #expect(text.contains(#""guided":true"#))
        #expect(try JSONDecoder().decode(TemplateDoc.self, from: Data(text.utf8)) == doc)
    }

    @Test func roundTrips() throws {
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8))
        let again = try JSONDecoder().decode(TemplateDoc.self, from: JSONEncoder().encode(doc))
        #expect(again == doc)
    }

    @Test func validationMirrorsZod() {
        #expect(throws: TemplateDoc.ValidationError.noBlocks) { try TemplateDoc(blocks: []).validate() }
        let plank = [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "x", sets: [TemplateSet(holdS: 30)])])]
        #expect(throws: TemplateDoc.ValidationError.restOutOfRange(901)) { try TemplateDoc(restS: 901, blocks: plank).validate() }
        #expect(throws: Never.self) { try TemplateDoc(restS: 900, blocks: plank).validate() }
        let noSets = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "x", sets: [])])])
        #expect(throws: TemplateDoc.ValidationError.itemWithoutSets(exerciseId: "x")) { try noSets.validate() }
        let badRir = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "x", sets: [TemplateSet(rirTarget: 6)]),
        ])])
        #expect(throws: TemplateDoc.ValidationError.rirOutOfRange(6)) { try badRir.validate() }
        #expect(throws: Never.self) { try TemplateDoc.empty.validate() }
    }

    // MARK: perf M2

    @Test func theMemoDecodesOncePerContent() throws {
        let memo = TemplateDocMemo()
        let data = Data(Self.wire.utf8)
        for _ in 0..<10 { _ = memo.doc(for: data) }
        #expect(memo.decodes == 1)
        #expect(memo.doc(for: data)?.allItems.count == 2)
        let other = try JSONEncoder().encode(TemplateDoc.empty)
        #expect(memo.doc(for: other)?.allItems.isEmpty == true)
        #expect(memo.decodes == 2)
    }

    @MainActor @Test func aRoutinesDocFollowsItsData() throws {
        let routine = Routine(name: "R", doc: try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8)))
        #expect(routine.doc.allItems.count == 2)
        routine.doc = .empty
        #expect(routine.doc.allItems.isEmpty)
        let plan = PlannedWorkout(date: "2026-10-05", name: "P", docData: Data(Self.wire.utf8))
        #expect(plan.templateDoc?.allItems.count == 2)
        plan.docData = try JSONEncoder().encode(TemplateDoc.empty)
        #expect(plan.templateDoc?.allItems.isEmpty == true)
    }

    @MainActor @Test func exerciseNamesComeFromOneFetch() throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench"))
        context.insert(Exercise(id: "row", name: "Row"))
        try context.save()
        #expect(Exercise.names(for: ["bench", "row", "bench", "missing"], in: context) == ["bench": "Bench", "row": "Row"])
        #expect(Exercise.names(for: [], in: context).isEmpty)
        let routine = Routine(name: "R", doc: try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8)))
        #expect(TrainView.summary(of: routine, names: ["pullups": "Pull-up"]) == "barbell-bench-press-medium-grip, Pull-up")
    }
}
