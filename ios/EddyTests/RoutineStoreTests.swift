import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineStoreTests {
    @Test func foldersAndRoutinesCRUD() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        let push = try store.createFolder(name: " Push ")
        let pull = try store.createFolder(name: "Pull")
        #expect(push.name == "Push")
        #expect(push.sort == 0)
        #expect(pull.sort == 1)

        let a = try store.createRoutine(name: "Push A", folderId: push.id)
        let b = try store.createRoutine(name: "Push B", folderId: push.id)
        let loose = try store.createRoutine(name: "Mobility", folderId: nil)
        #expect(try store.routines(in: push.id).map(\.name) == ["Push A", "Push B"])
        #expect(try store.routines(in: nil).map(\.name) == ["Mobility"])

        try store.moveRoutines(in: push.id, from: [1], to: 0)
        #expect(try store.routines(in: push.id).map(\.name) == ["Push B", "Push A"])

        try store.move(loose, toFolder: pull.id)
        #expect(try store.routines(in: pull.id).map(\.id) == [loose.id])

        try store.deleteFolder(push)
        #expect(push.isDeleted)
        #expect(try store.folders().map(\.name) == ["Pull"])
        #expect(Set(try store.routines(in: nil).map(\.id)) == [a.id, b.id])
        #expect(a.needsSync && b.needsSync && push.needsSync)
    }

    @Test func deleteIsTombstoneAndDuplicateCopiesDoc() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "pushups", sets: [TemplateSet(repsMin: 10)])])])
        let r = try store.createRoutine(name: "A", folderId: nil, doc: doc)
        let copy = try store.duplicate(r)
        #expect(copy.name == "A copy")
        #expect(copy.doc == doc)
        try store.deleteRoutine(r)
        #expect(r.isDeleted)
        #expect(try context.fetch(FetchDescriptor<Routine>()).count == 2)   // rows are never removed
        #expect(try store.routines(in: nil).map(\.name) == ["A copy"])
    }

    @Test func reorderFolders() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        for n in ["A", "B", "C"] { try store.createFolder(name: n) }
        try store.moveFolders(from: [2], to: 0)
        #expect(try store.folders().map(\.name) == ["C", "A", "B"])
    }
}
