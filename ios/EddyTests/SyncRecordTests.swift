import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SyncRecordTests {
    @Test func touchMarksDirtyAndStampsTime() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Push", createdAt: t0, updatedAt: t0, needsSync: false)
        context.insert(f)
        let later = t0.addingTimeInterval(60)
        f.touch(at: later)
        #expect(f.needsSync)
        #expect(f.updatedAt == later)
        f.needsSync = false
        f.markDeleted(at: later.addingTimeInterval(1))
        #expect(f.isDeleted)
        #expect(f.needsSync)
        #expect(f.toRow()["deleted_at"] == .string(iso(later.addingTimeInterval(1))))
    }

    @Test func lastWriterWinsKeepsNewerLocalEdit() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Local", createdAt: t0, updatedAt: t0.addingTimeInterval(100), needsSync: true)
        context.insert(f)
        var row = f.toRow()
        row["name"] = .string("Server")
        row["updated_at"] = .string(iso(t0.addingTimeInterval(50)))
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Local")
        #expect(f.needsSync)

        row["updated_at"] = .string(iso(t0.addingTimeInterval(200)))
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Server")
        #expect(f.needsSync == false)
    }

    @Test func cleanLocalRowAlwaysTakesServerRow() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Old", createdAt: t0, updatedAt: t0.addingTimeInterval(100), needsSync: false)
        context.insert(f)
        var row = f.toRow()
        row["name"] = .string("Server")
        row["updated_at"] = .string(iso(t0))   // older, but local is clean: server is authoritative
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Server")
    }

    @Test func applyRejectsRowWithoutId() throws {
        let context = try makeContext()
        #expect(throws: RowError.missing("id")) {
            try RoutineFolder.apply(row: ["updated_at": .string(iso(t0))], in: context)
        }
    }
}
