import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// Notifications §9.8: every logged set (a notification answer, the Today tick, the Live Activity tick, a manual entry,
/// MCP or another device by sync) moves the pending GTG prompts, and the Today card, the GTG day Live Activity and the
/// pending notifications all read the same schedule.
@MainActor
@Suite struct GTGAdaptiveRescheduleTests {
    let wedNine = GTGTestSupport.utc("2026-10-06T22:00:00Z") // Wed 7 Oct 09:00 AEDT

    func setUp(mode: GTGScheduleMode) throws -> (ModelContext, GTGProgram) {
        let context = try GTGTestSupport.container().mainContext
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                 intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], scheduleMode: mode)
        context.insert(program)
        context.insert(UserSettings(id: UUID(), timezone: "Australia/Sydney"))
        try context.save()
        return (context, program)
    }

    func fireDates(_ center: FakeGTGCenter) -> [Date] {
        center.gtgIDs.compactMap { Double($0.dropFirst(GTGNotificationContent.identifierPrefix.count)) }
            .map { Date(timeIntervalSince1970: $0) }.sorted()
    }

    func minutes(after start: Date, _ m: Double) -> Date { start.addingTimeInterval(m * 60) }

    @Test func aSetLoggedLateMovesTheNextPromptAndItsPromptAt() async throws {
        let (context, program) = try setUp(mode: .rest)
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        await service.reschedule(now: minutes(after: wedNine, -1))
        #expect(fireDates(center).first == wedNine)

        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                              at: minutes(after: wedNine, 30)))
        try context.save()
        await service.reschedule(now: minutes(after: wedNine, 31))

        let dates = fireDates(center)
        // Only the next prompt per day is pending (spec §4 D): 10:30 today, then each later day's first.
        #expect(dates == [GTGTestSupport.utc("2026-10-06T23:30:00Z"), GTGTestSupport.utc("2026-10-07T22:00:00Z"),
                          GTGTestSupport.utc("2026-10-08T22:00:00Z"), GTGTestSupport.utc("2026-10-09T22:00:00Z")])
        let first = try #require(center.pending.first { $0.identifier == GTGNotificationContent.identifier(for: dates[0]) })
        #expect(GTGNotificationContent.promptAt(from: first.content.userInfo) == dates[0])
    }

    @Test func aSetPulledBySyncRespacesAFitTheWindowProgram() async throws {
        let (context, program) = try setUp(mode: .fitWindow)
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        // Another device logged set 1 at 09:05; it arrives as a pulled row.
        let other = GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: minutes(after: wedNine, 5))
        var row = other.toRow()
        row["updated_at"] = .string(ISO8601.string(from: minutes(after: wedNine, 6)))
        try GTGSet.apply(row: row, in: context)
        try context.save()
        await service.reschedule(now: minutes(after: wedNine, 6))

        let today = fireDates(center).filter { $0 <= minutes(after: wedNine, 8 * 60) }
        #expect(today == [GTGTestSupport.utc("2026-10-06T23:04:00Z")])   // 10:04, the next of the other 8 sets
    }

    /// Final review: right after a workout, the prompt that fell inside it was never sent, so the next one is scheduled.
    @Test func aFinishedWorkoutLeavesTheNextPromptScheduled() async throws {
        let (context, program) = try setUp(mode: .rest)
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: minutes(after: wedNine, 5)))
        context.insert(Workout(name: "Push", startedAt: minutes(after: wedNine, 60), endedAt: minutes(after: wedNine, 120)))
        try context.save()
        let center = FakeGTGCenter()
        await GTGNotificationService(container: context.container, center: center).reschedule(now: minutes(after: wedNine, 121))
        #expect(fireDates(center).first == minutes(after: wedNine, 125))   // 11:05
    }

    /// Spec §4 D: an unanswered prompt stays the one waiting; no new countdown starts today, and each later day still
    /// gets its first prompt, so one ignored prompt never silences the program for good.
    @Test func aDuePromptHoldsAndOnlyLaterDaysFirstPromptsArePending() async throws {
        let (context, program) = try setUp(mode: .rest)
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        await service.reschedule(now: minutes(after: wedNine, 31))
        #expect(fireDates(center) == [GTGTestSupport.utc("2026-10-07T22:00:00Z"), GTGTestSupport.utc("2026-10-08T22:00:00Z"),
                                      GTGTestSupport.utc("2026-10-09T22:00:00Z")])

        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                              at: minutes(after: wedNine, 40)))
        try context.save()
        await service.reschedule(now: minutes(after: wedNine, 41))
        #expect(fireDates(center) == [GTGTestSupport.utc("2026-10-06T23:40:00Z"), GTGTestSupport.utc("2026-10-07T22:00:00Z"),
                                      GTGTestSupport.utc("2026-10-08T22:00:00Z"), GTGTestSupport.utc("2026-10-09T22:00:00Z")])
    }

    @Test func theTodayCardTheLiveActivityAndThePendingPromptsAgree() async throws {
        let (context, program) = try setUp(mode: .rest)
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                              at: minutes(after: wedNine, 10)))
        try context.save()
        let now = minutes(after: wedNine, 11)
        let center = FakeGTGCenter()
        await GTGNotificationService(container: context.container, center: center).reschedule(now: now)
        let input = try GTGScheduleInput.load(from: context, now: now)
        let next = input.nextPrompt(now: now)
        #expect(next == minutes(after: wedNine, 70))                 // 10:10
        #expect(fireDates(center).first == next)
        #expect(GTGDayActivityController.state(input: input, now: now).nextPromptAt == next)
    }

    @Test func promptsALaterSetAnsweredAreClearedFromTheLockScreen() async throws {
        let (context, program) = try setUp(mode: .rest)
        let snapshot = program.snapshot(exerciseName: "Pull-ups")
        let tenOClock = minutes(after: wedNine, 60)
        let delivered = try #require(GTGNotificationContent.request(for: GTGPrompt(fireDate: tenOClock, programIDs: [program.id]),
                                                                    programs: [program.id: snapshot], now: tenOClock))
        let items = [GTGPromptProgram(programId: program.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)]
        let snooze = try #require(GTGNotificationContent.snoozeRequest(programs: items, promptAt: tenOClock,
                                                                       fireDate: minutes(after: wedNine, 76), now: tenOClock))
        let center = FakeGTGCenter()
        center.delivered = [delivered.identifier]
        center.deliveredRequestList = [delivered]
        center.pending = [snooze]
        // The other device (or the Today tick) logged a set at 10:05, after the 10:00 prompt.
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                              at: minutes(after: wedNine, 65)))
        try context.save()

        await GTGNotificationService(container: context.container, center: center).reschedule(now: minutes(after: wedNine, 66))

        #expect(center.deliveredRequestList.isEmpty)
        #expect(!center.pending.contains { $0.identifier == snooze.identifier })
        #expect(fireDates(center).first == minutes(after: wedNine, 125))  // 11:05
    }

    @Test func theLogStoreRefusesAnAnswerToAPromptALaterSetAnswered() async throws {
        let (context, program) = try setUp(mode: .rest)
        let ten = minutes(after: wedNine, 60)
        // A tick on Today at 10:15, without a prompt.
        context.insert(GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: minutes(after: ten, 15)))
        try context.save()
        let store = GTGLogStore(modelContainer: context.container)
        let entry = GTGLogEntry(programId: program.id, exerciseId: "pullups", reps: 5, status: .done)
        // The 10:00 prompt answered at 10:40 (another device's lock screen before it synced): already answered.
        #expect(try await store.log([entry], at: minutes(after: ten, 40), promptAt: ten) == 0)
        // The next prompt (11:15) answered at 11:16 is a new set.
        #expect(try await store.log([entry], at: minutes(after: ten, 76), promptAt: minutes(after: ten, 75)) == 1)
        #expect(try ModelContext(context.container).fetchCount(FetchDescriptor<GTGSet>()) == 2)
    }

    @Test func scheduleModeAndMinSpacingSyncAndSurviveAnOlderRow() throws {
        let context = try GTGTestSupport.container().mainContext
        let t = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, scheduleMode: .fitWindow, minSpacingMin: 45, now: t)
        context.insert(program)
        let row = program.toRow()
        #expect(row["schedule_mode"] == .string("fit_window"))
        #expect(row["min_spacing_min"] == .number(45))

        let target = try GTGTestSupport.container().mainContext
        try GTGProgram.apply(row: row, in: target)
        let copy = try #require(try target.fetch(FetchDescriptor<GTGProgram>()).first)
        #expect(copy.scheduleModeValue == .fitWindow)
        #expect(copy.minSpacingMin == 45)

        // A row without the columns (a server before migration 0015) keeps the local values.
        var older = row
        older.removeValue(forKey: "schedule_mode")
        older.removeValue(forKey: "min_spacing_min")
        older["updated_at"] = .string(ISO8601.string(from: t.addingTimeInterval(60)))
        try GTGProgram.apply(row: older, in: target)
        #expect(copy.scheduleModeValue == .fitWindow)
        #expect(copy.minSpacingMin == 45)
        #expect(copy.snapshot(exerciseName: "Pull-ups").scheduleMode == .fitWindow)

        // Defaults for a new program: rest-based, 30 min.
        let plain = GTGProgram(exerciseId: "pushups", repsPerSet: 8)
        #expect(plain.scheduleModeValue == .rest)
        #expect(plain.toRow()["min_spacing_min"] == .number(30))
        #expect(SyncEngine.contractVersion >= 3)
    }

    @Test func theEditorDraftCarriesTheScheduleChoice() throws {
        var draft = GTGProgramDraft()
        #expect(draft.scheduleMode == .rest)
        #expect(draft.minSpacingMin == 30)
        draft.exerciseId = "pullups"
        draft.scheduleMode = .fitWindow
        draft.minSpacingMin = 45
        #expect(draft.scheduleExplainer.contains("9 sets"))
        #expect(draft.scheduleExplainer.contains("45 min"))
        draft.intervalMin = 30                       // the minimum never exceeds the interval
        #expect(draft.minSpacingMin == 30)
        #expect(draft.minSpacingBounds == 10...30)
        let program = try #require(draft.makeProgram())
        #expect(program.scheduleModeValue == .fitWindow)
        #expect(program.minSpacingMin == 30)
        #expect(GTGProgramDraft(program: program).scheduleMode == .fitWindow)
        draft.scheduleMode = .rest
        #expect(draft.scheduleExplainer.contains("30 min after it"))
    }
}
