import Foundation
import SwiftData
import Testing
@testable import Eddy

/// The notification columns on the synced models (notifications spec §5.1, §6.2, §9.3, §9.4).
@MainActor
@Suite struct NotificationSyncTests {
    @Test func userSettingsNotificationsRoundTripAndNullMeansDefaults() throws {
        let context = try makeContext()
        let id = UUIDv7.make()
        let settings = UserSettings(id: id)
        context.insert(settings)
        #expect(settings.toRow()["notifications"] == .null)
        #expect(settings.notificationPrefs == NotificationPrefs())

        var row = settings.toRow()
        row["updated_at"] = .string(iso(t0.addingTimeInterval(60)))
        row["notifications"] = .object(["gtg": .object(["pause_lead_h": .number(6), "future": .bool(true)])])
        try UserSettings.apply(row: row, in: context)
        #expect(settings.notificationPrefs.gtgPauseLeadH == 6)
        #expect(settings.toRow()["notifications"]?.objectValue?["gtg"]?.objectValue?["future"] == .bool(true))

        row["updated_at"] = .string(iso(t0.addingTimeInterval(120)))
        row["notifications"] = .null
        try UserSettings.apply(row: row, in: context)
        #expect(settings.notifications.isEmpty)
        #expect(settings.toRow()["notifications"] == .null)
    }

    @Test func plannedWorkoutStartTimeAndReminderSync() throws {
        let context = try makeContext()
        let plan = PlannedWorkout(date: "2026-10-05", name: "Push", docData: Data(#"{"v":1,"blocks":[]}"#.utf8))
        context.insert(plan)
        #expect(plan.toRow()["start_time"] == .null)
        #expect(plan.toRow()["remind_before_min"] == .null)

        var row = plan.toRow()
        row["updated_at"] = .string(iso(Date.now.addingTimeInterval(60)))
        row["start_time"] = .string("17:30")
        row["remind_before_min"] = .number(30)
        try PlannedWorkout.apply(row: row, in: context)
        #expect(plan.startTime == "17:30")
        #expect(plan.remindBeforeMin == 30)
        #expect(plan.toRow()["start_time"] == .string("17:30"))

        // A row from a server without the columns leaves them alone.
        row["updated_at"] = .string(iso(Date.now.addingTimeInterval(120)))
        row.removeValue(forKey: "start_time")
        row.removeValue(forKey: "remind_before_min")
        try PlannedWorkout.apply(row: row, in: context)
        #expect(plan.startTime == "17:30")
        #expect(plan.remindBeforeMin == 30)
    }

    @Test func gtgPromptAtAndPausedUntilSync() throws {
        let context = try makeContext()
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        context.insert(program)
        program.pausedUntil = t0
        #expect(program.toRow()["paused_until"] == .string(iso(t0)))
        let set = GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: t0, promptAt: t0)
        context.insert(set)
        #expect(set.toRow()["prompt_at"] == .string(iso(t0)))

        var row = set.toRow()
        row["updated_at"] = .string(iso(Date.now.addingTimeInterval(60)))
        row["prompt_at"] = .null
        try GTGSet.apply(row: row, in: context)
        #expect(set.promptAt == nil)
    }

    @Test func aDuplicatePromptRejectionDropsTheLocalCopy() async throws {
        let context = try makeContext()
        let set = GTGSet(programId: UUID(), exerciseId: "pullups", reps: 5, status: .done, at: t0, promptAt: t0)
        context.insert(set)
        try context.save()
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [
            SyncRejection(table: "gtg_sets", id: set.syncId, reason: "duplicate: program_id,prompt_at already used by x"),
        ])])
        try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(try context.fetchCount(FetchDescriptor<GTGSet>()) == 0)
        #expect(LocalStore.rejectedChanges(context) == 0)
        #expect(SyncEngine.dropsLocalCopy(table: "gtg_sets", reason: "duplicate: x"))
        #expect(!SyncEngine.dropsLocalCopy(table: "activities", reason: "duplicate: x"))
        #expect(!SyncEngine.dropsLocalCopy(table: "gtg_sets", reason: "forbidden"))
    }

    @Test func theLogStoreRefusesASecondAnswerToTheSamePrompt() async throws {
        let container = try GTGTestSupport.container()
        let setup = ModelContext(container)
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        setup.insert(program)
        try setup.save()
        let prompt = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        let store = GTGLogStore(modelContainer: container)
        let entry = GTGLogEntry(programId: program.id, exerciseId: "pullups", reps: 5, status: .done)
        #expect(try await store.log([entry], at: prompt.addingTimeInterval(30), promptAt: prompt) == 1)
        #expect(try await store.log([entry], at: prompt.addingTimeInterval(60), promptAt: prompt) == 0)
        #expect(try await store.log([entry], at: prompt.addingTimeInterval(90)) == 1)   // Today / MCP: never compared
        let rows = try ModelContext(container).fetch(FetchDescriptor<GTGSet>())
        #expect(rows.count == 2)
        #expect(rows.filter { $0.promptAt == prompt }.count == 1)
    }
}
