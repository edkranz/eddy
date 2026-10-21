import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineDraftTests {
    @Test func addExerciseUsesTrackingDefaults() throws {
        var d = RoutineDraft()
        d.name = "Upper"
        d.addExercise("bench", tracking: .weightReps, restS: 120)
        d.addExercise("plank", tracking: .hold, restS: nil)
        #expect(d.entries[0].item.sets.count == 3)
        #expect(d.entries[0].item.sets[0] == TemplateSet(type: .normal, repsMin: 8, repsMax: 12, rirTarget: 2))
        #expect(d.entries[0].item.restS == 120)
        #expect(d.entries[1].item.sets[0].holdS == 30)
        let doc = try d.buildDoc()
        #expect(doc.blocks.map(\.kind) == [.main])
        #expect(doc.blocks[0].items.map(\.exerciseId) == ["bench", "plank"])
    }

    @Test func aCopiedSetIsNotAnotherMaxTest() {
        var d = RoutineDraft()
        d.addExercise("bench", tracking: .weightReps, restS: nil)
        d.entries[0].item.sets[2].maxTest = true
        d.addSet(to: 0)
        #expect(d.entries[0].item.sets.count == 4)
        #expect(d.entries[0].item.sets[2].maxTest == true)
        #expect(d.entries[0].item.sets[3].maxTest == nil)
        #expect(d.entries[0].item.sets[3].repsMax == 12)
    }

    @Test func addToSupersetAndDissolve() {
        var d = RoutineDraft()
        d.addExercise("a", tracking: .weightReps, restS: nil)
        d.addExercise("b", tracking: .weightReps, restS: nil)
        d.addExercise("c", tracking: .weightReps, restS: nil)
        d.setSuperset(0, members: [d.entries[2].id])
        #expect(d.entries.map(\.item.exerciseId) == ["a", "c", "b"])
        #expect(d.entries.map(\.item.superset) == ["A", "A", nil])
        d.setSuperset(0, members: [d.entries[1].id, d.entries[2].id])
        #expect(d.entries.map(\.item.superset) == ["A", "A", "A"])
        #expect(d.supersetMembers(of: 2).count == 2)
        d.removeFromSuperset(2)                // b leaves, a–c stay
        #expect(d.entries.map(\.item.superset) == ["A", "A", nil])
        d.removeEntry(at: 1)                   // a alone in its superset → dissolved
        #expect(d.entries.map(\.item.superset) == [nil, nil])
    }

    @Test func setEditingKeepsAtLeastOne() {
        var d = RoutineDraft()
        d.addExercise("a", tracking: .duration, restS: nil)
        #expect(d.entries[0].item.sets.count == 1)
        d.removeSet(0, from: 0)
        #expect(d.entries[0].item.sets.count == 1)
        d.entries[0].item.sets[0].rirTarget = 1
        d.addSet(to: 0)
        #expect(d.entries[0].item.sets[1].rirTarget == 1)
    }

    @Test func blocksAreGroupedInOrder() throws {
        var d = RoutineDraft()
        d.name = "Full"
        d.addExercise("main1", tracking: .weightReps, restS: nil)
        d.addExercise("warm", tracking: .duration, restS: nil, block: .warmup)
        d.addExercise("cool", tracking: .hold, restS: nil, block: .cooldown)
        #expect(d.entries.map(\.item.exerciseId) == ["warm", "main1", "cool"])
        let doc = try d.buildDoc()
        #expect(doc.blocks.map(\.kind) == [.warmup, .main, .cooldown])
    }

    @Test func emptyNameIsRejectedAndEmptyRoutineIsValid() throws {
        var d = RoutineDraft()
        #expect(throws: RoutineDraft.DraftError.emptyName) { try d.buildDoc() }
        d.name = "Later"
        #expect(try d.buildDoc() == TemplateDoc.empty)
    }

    /// "Default rest": the routine's own default, kept on the doc; its items keep no rest of their own unless set.
    @Test func theRoutineDefaultRestIsKeptOnTheDoc() throws {
        let context = try makeContext()
        var d = RoutineDraft()
        d.name = "Mobility"
        d.restS = 20
        d.addExercise("plank", tracking: .hold, restS: nil)
        let doc = try d.buildDoc()
        #expect(doc.restS == 20)
        #expect(doc.blocks[0].items[0].restS == nil)
        let reloaded = RoutineDraft(routine: try RoutineStore(context: context).save(d, into: nil))
        #expect(reloaded.restS == 20)
        // A guided flag from an older doc survives an edit untouched.
        var old = reloaded
        old.guided = true
        #expect(try old.buildDoc().guided == true)
    }

    /// The rest an item uses: its own, else the routine's default, else the Settings default.
    @Test func restResolvesItemThenRoutineThenSettings() {
        #expect(RestDefaults.resolve(item: 90, routine: 30, settings: 120) == 90)
        #expect(RestDefaults.resolve(item: nil, routine: 30, settings: 120) == 30)
        #expect(RestDefaults.resolve(item: nil, routine: nil, settings: 120) == 120)
        #expect(RestDefaults.resolve(item: 0, routine: 30, settings: 120) == 0)   // "Off" is a rest of its own
    }

    @Test func savesThroughStoreAndReloads() throws {
        let context = try makeContext()
        var d = RoutineDraft()
        d.name = "Legs"
        d.addExercise("squat", tracking: .weightReps, restS: 180)
        let r = try RoutineStore(context: context).save(d, into: nil)
        let reloaded = RoutineDraft(routine: r)
        #expect(reloaded.name == "Legs")
        #expect(reloaded.entries.map(\.item) == d.entries.map(\.item))
    }
}
