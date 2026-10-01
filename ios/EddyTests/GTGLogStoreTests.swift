import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct GTGLogStoreTests {
    @Test func writesDirtyRowsForLivePrograms() async throws {
        let container = try GTGTestSupport.container()
        let setup = ModelContext(container)
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        setup.insert(program)
        try setup.save()
        let at = GTGTestSupport.utc("2026-10-02T00:00:00Z")

        let written = try await GTGLogStore(modelContainer: container).log(
            [GTGLogEntry(programId: program.id, exerciseId: "pullups", reps: 6, status: .done)], at: at)

        #expect(written == 1)
        let rows = try ModelContext(container).fetch(FetchDescriptor<GTGSet>())
        #expect(rows.count == 1)
        #expect(rows[0].programId == program.id)
        #expect(rows[0].reps == 6)
        #expect(rows[0].statusValue == .done)
        #expect(rows[0].at == at)
        #expect(rows[0].needsSync == true)
    }

    @Test func skipsDeletedAndUnknownPrograms() async throws {
        let container = try GTGTestSupport.container()
        let setup = ModelContext(container)
        let deleted = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        deleted.deletedAt = .now
        setup.insert(deleted)
        try setup.save()

        let written = try await GTGLogStore(modelContainer: container).log([
            GTGLogEntry(programId: deleted.id, exerciseId: "pullups", reps: 5, status: .done),
            GTGLogEntry(programId: UUID(), exerciseId: "pushups", reps: 5, status: .done),
        ], at: .now)

        #expect(written == 0)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<GTGSet>()) == 0)
    }

    @Test func usesTheProgramsCurrentExerciseNotTheNotificationPayload() async throws {
        let container = try GTGTestSupport.container()
        let setup = ModelContext(container)
        let program = GTGProgram(exerciseId: "chin-up", repsPerSet: 5)
        setup.insert(program)
        try setup.save()
        try await GTGLogStore(modelContainer: container).log(
            [GTGLogEntry(programId: program.id, exerciseId: "pullups", reps: 5, status: .done)], at: .now)
        #expect(try ModelContext(container).fetch(FetchDescriptor<GTGSet>()).first?.exerciseId == "chin-up")
    }

    @Test func mapsActionIdentifiers() {
        #expect(GTGNotificationDelegate.action(for: "GTG_DONE", userText: nil) == .done)
        #expect(GTGNotificationDelegate.action(for: "GTG_SKIP", userText: nil) == .skip)
        #expect(GTGNotificationDelegate.action(for: "GTG_OTHER", userText: "7") == .otherReps("7"))
        #expect(GTGNotificationDelegate.action(for: "GTG_OTHER", userText: nil) == .otherReps(""))
        #expect(GTGNotificationDelegate.action(for: "com.apple.UNNotificationDefaultActionIdentifier", userText: nil) == nil)
    }
}
