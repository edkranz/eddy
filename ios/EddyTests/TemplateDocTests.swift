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

    @Test func roundTrips() throws {
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8))
        let again = try JSONDecoder().decode(TemplateDoc.self, from: JSONEncoder().encode(doc))
        #expect(again == doc)
    }

    @Test func validationMirrorsZod() {
        #expect(throws: TemplateDoc.ValidationError.noBlocks) { try TemplateDoc(blocks: []).validate() }
        let noSets = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "x", sets: [])])])
        #expect(throws: TemplateDoc.ValidationError.itemWithoutSets(exerciseId: "x")) { try noSets.validate() }
        let badRir = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "x", sets: [TemplateSet(rirTarget: 6)]),
        ])])
        #expect(throws: TemplateDoc.ValidationError.rirOutOfRange(6)) { try badRir.validate() }
        #expect(throws: Never.self) { try TemplateDoc.empty.validate() }
    }
}
