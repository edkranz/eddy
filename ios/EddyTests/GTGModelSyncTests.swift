import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct GTGModelSyncTests {
    /// Spec §6: the max-test interval syncs; a row from an older server (no column) keeps the local value; it is sent clamped.
    @Test func maxTestIntervalRoundTripsAndAnOlderRowKeepsTheLocalValue() throws {
        let target = try GTGTestSupport.container()
        let t = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, now: t)
        #expect(program.maxTestIntervalDays == 14)
        program.maxTestIntervalDays = 30
        var row = program.toRow()
        #expect(row["max_test_interval_days"] == .number(30))
        try GTGProgram.apply(row: row, in: target.mainContext)
        let copy = try #require(try target.mainContext.fetch(FetchDescriptor<GTGProgram>()).first)
        #expect(copy.maxTestIntervalDays == 30)
        row["max_test_interval_days"] = nil
        row["updated_at"] = .string("2026-10-03T00:00:00.000Z")
        try GTGProgram.apply(row: row, in: target.mainContext)
        #expect(copy.maxTestIntervalDays == 30)
        program.maxTestIntervalDays = 100
        #expect(program.toRow()["max_test_interval_days"] == .number(60))
    }

    @Test func programRoundTripsThroughARow() throws {
        let source = try GTGTestSupport.container()
        let target = try GTGTestSupport.container()
        let t = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "08:30", windowEnd: "18:00",
                                 intervalMin: 45, weekdays: [5, 1, 3], active: true, currentMax: 11, maxTestedAt: t, now: t)
        source.mainContext.insert(program)

        let row = program.toRow()
        #expect(row["id"] == .string(program.id.uuidString.lowercased()))
        #expect(row["weekdays"] == .array([.number(1), .number(3), .number(5)]))
        #expect(row["active"] == .bool(true))
        #expect(row["max_tested_at"] == .string("2026-10-02T00:00:00.000Z"))
        #expect(row["deleted_at"] == .null)

        try GTGProgram.apply(row: row, in: target.mainContext)
        let copy = try #require(try target.mainContext.fetch(FetchDescriptor<GTGProgram>()).first)
        #expect(copy.id == program.id)
        #expect(copy.exerciseId == "pullups")
        #expect(copy.windowStart == "08:30")
        #expect(copy.intervalMin == 45)
        #expect(copy.weekdays == [1, 3, 5])
        #expect(copy.currentMax == 11)
        #expect(copy.maxTestedAt == t)
        #expect(copy.needsSync == false)
    }

    @Test func setRoundTripsThroughARow() throws {
        let target = try GTGTestSupport.container()
        let t = GTGTestSupport.utc("2026-10-02T01:02:03Z")
        let set = GTGSet(programId: UUID(), exerciseId: "pullups", reps: 6, status: .done, at: t, now: t)
        let row = set.toRow()
        #expect(row["status"] == .string("done"))
        #expect(row["reps"] == .number(6))
        #expect(row["program_id"] == .string(set.programId.wireString))
        try GTGSet.apply(row: row, in: target.mainContext)
        let copy = try #require(try target.mainContext.fetch(FetchDescriptor<GTGSet>()).first)
        #expect(copy.programId == set.programId)
        #expect(copy.statusValue == .done)
        #expect(copy.at == t)
        #expect(copy.needsSync == false)
    }

    @Test func newerLocalEditIsNotOverwrittenByAnOlderServerRow() throws {
        let container = try GTGTestSupport.container()
        let old = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, now: old)
        container.mainContext.insert(program)
        let staleRow = program.toRow()
        program.repsPerSet = 7
        program.touch(at: GTGTestSupport.utc("2026-10-02T02:00:00Z"))
        try GTGProgram.apply(row: staleRow, in: container.mainContext)
        #expect(program.repsPerSet == 7)
        #expect(program.needsSync == true)
    }

    @Test func registryIncludesGTGTables() {
        let names = SyncRegistry.types.map { $0.tableName }
        #expect(names.contains("gtg_programs"))
        #expect(names.contains("gtg_sets"))
    }

    @Test func signOutWipeRemovesGTGRows() throws {
        let context = try GTGTestSupport.container().mainContext
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        context.insert(program)
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: .now))
        try context.save()
        try LocalStore.wipeUserData(context)
        #expect(try context.fetchCount(FetchDescriptor<GTGProgram>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<GTGSet>()) == 0)
    }
}
