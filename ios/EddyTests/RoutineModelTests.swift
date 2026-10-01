import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineModelTests {
    static let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
        TemplateItem(exerciseId: "pullups", superset: "A", restS: 90,
                     sets: [TemplateSet(type: .normal, repsMin: 5, repsMax: 8, assistKg: 16, rirTarget: 2)]),
    ])])

    @Test func routineDocSurvivesPersistence() throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "Pull", createdAt: t0, updatedAt: t0)
        let r = Routine(folderId: folder.id, name: "Pull A", notes: "Grip", doc: Self.doc, createdAt: t0, updatedAt: t0)
        context.insert(folder)
        context.insert(r)
        try context.save()
        let fetched = try #require(try Routine.find(id: r.id, in: context))
        #expect(fetched.doc == Self.doc)
        #expect(fetched.folderId == folder.id)
    }

    @Test func routineRowCarriesDocAsJSON() throws {
        let context = try makeContext()
        let r = Routine(name: "Pull A", doc: Self.doc, createdAt: t0, updatedAt: t0)
        context.insert(r)
        let row = r.toRow()
        #expect(row["folder_id"] == .null)
        #expect(row["notes"] == .null)
        let doc = try #require(row["doc"]?.objectValue)
        #expect(doc["v"] == .number(1))
        #expect(try row["doc"]!.decode(TemplateDoc.self) == Self.doc)

        let other = try makeContext()
        try Routine.apply(row: row, in: other)
        #expect(try Routine.find(id: r.id, in: other)?.doc == Self.doc)
    }

    @Test func folderRowRoundTrip() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Legs", sort: 3, createdAt: t0, updatedAt: t0)
        context.insert(f)
        let other = try makeContext()
        try RoutineFolder.apply(row: f.toRow(), in: other)
        let copy = try #require(try RoutineFolder.find(id: f.id, in: other))
        #expect(copy.name == "Legs")
        #expect(copy.sort == 3)
    }
}
