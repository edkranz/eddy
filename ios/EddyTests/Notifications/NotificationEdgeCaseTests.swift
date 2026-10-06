import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Edge cases from the notifications review: variant groups, the hold look-ahead, the sync upgrade re-pull, duplicate
/// GTG answers, the rest timer after a relaunch, and where the permission explanation is shown.
@MainActor
@Suite struct NotificationEdgeCaseTests {
    let tz = GTGTestSupport.sydney
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)

    // MARK: GTG holds

    @Test func theHoldLookAheadFollowsThePromptHorizon() throws {
        #expect(GTGHoldPlanner.Settings(horizonHours: 72).lookaheadDays == 4)
        #expect(GTGHoldPlanner.Settings(horizonHours: 12).lookaheadDays == 2)
        #expect(GTGHoldPlanner.Settings(NotificationPrefs()).horizonHours == NotificationPrefs.defaults.gtgHorizonH)
        let program = GTGProgramSnapshot(id: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "06:00", windowEnd: "22:00", intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
        let muscles: [String: Set<String>] = ["pullups": ["lats"], "row": ["lats"]]
        let now = GTGTestSupport.utc("2026-10-04T21:00:00Z")   // Mon 5 Oct, 08:00 AEDT
        // Thu 8 Oct is day +3: prompts 72 h ahead reach it, so its session already holds them.
        let thursday = GTGHoldPlan(id: UUID(), name: "Pull", date: "2026-10-08", startTime: "07:00", mainExerciseIds: ["row"],
                                   fatigueExerciseIds: [])
        #expect(GTGHoldPlanner.holds(plans: [thursday], programs: [program], primaryMuscles: muscles,
                                     settings: .init(horizonHours: 72), now: now, timeZone: tz).count == 1)
        // Yesterday's late session still holds the small hours of today.
        let lateYesterday = GTGHoldPlan(id: UUID(), name: "Pull", date: "2026-10-04", startTime: "23:30", mainExerciseIds: ["row"],
                                        fatigueExerciseIds: [])
        let early = GTGTestSupport.utc("2026-10-04T13:30:00Z")   // Mon 00:30 AEDT
        #expect(GTGHoldPlanner.holds(plans: [lateYesterday], programs: [program], primaryMuscles: muscles,
                                     settings: .init(), now: early, timeZone: tz).count == 1)
    }

    @Test func aStartedVariantStopsItsGroupFromHoldingPrompts() throws {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "row", repsPerSet: 5))
        let gym = PlannedWorkout(date: "2026-10-05", name: "Pull (Gym)", variantGroup: "2026-10-05", docData: docData)
        let home = PlannedWorkout(date: "2026-10-05", name: "Pull (Home)", variantGroup: "2026-10-05", docData: docData)
        gym.startTime = "17:30"
        home.startTime = "17:30"
        [gym, home].forEach(context.insert)
        try context.save()
        #expect(try GTGScheduleInput.load(from: context).holdPlans.count == 2)
        gym.statusValue = .started
        try context.save()
        #expect(try GTGScheduleInput.load(from: context).holdPlans.isEmpty)
    }

    // MARK: Time and reminder

    @Test func setTimeMovesEveryPlannedVariantOfTheSession() throws {
        let context = try makeContext()
        let gym = PlannedWorkout(date: "2026-10-05", name: "Pull (Gym)", variantGroup: "g", docData: docData)
        let home = PlannedWorkout(date: "2026-10-05", name: "Pull (Home)", variantGroup: "g", docData: docData)
        let skipped = PlannedWorkout(date: "2026-10-05", name: "Pull (Park)", status: .skipped, variantGroup: "g", docData: docData)
        let otherDay = PlannedWorkout(date: "2026-10-06", name: "Pull", variantGroup: "g", docData: docData)
        [gym, home, skipped, otherDay].forEach(context.insert)
        try context.save()
        let host = FakeWorkoutHost()
        try TodayActions(host: host).setTime(gym, startTime: "18:00", remindBeforeMin: 30)
        #expect(gym.startTime == "18:00" && home.startTime == "18:00")
        #expect(gym.remindBeforeMin == 30 && home.remindBeforeMin == 30)
        #expect(skipped.startTime == nil)
        #expect(otherDay.startTime == nil)
        #expect(host.syncs == 1)
    }

    // MARK: Sync

    @Test func anUpgradeRePullsEverythingOnceBeforePushing() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        defaults.set(7, forKey: SyncEngine.cursorKey)   // synced by a build that did not know start_time
        let plan = PlannedWorkout(date: "2026-10-05", name: "Pull", docData: docData)
        context.insert(plan)
        plan.needsSync = false
        try context.save()
        var row = plan.toRow()
        row["start_time"] = .string("17:30")
        row["remind_before_min"] = .number(30)
        row["updated_at"] = .string(iso(plan.updatedAt))
        let api = FakeSyncAPI(responses: [
            SyncResponse(cursor: 5, hasMore: false, changes: [SyncChange(table: "planned_workouts", row: row)], rejected: []),
            SyncResponse(cursor: 8, hasMore: false, changes: [], rejected: []),
            SyncResponse(cursor: 8, hasMore: false, changes: [], rejected: []),
        ])
        let engine = SyncEngine(context: context, api: api, defaults: defaults)
        try await engine.sync()
        #expect(api.requests.map(\.cursor) == [0, 7])
        #expect(api.requests[0].changes.isEmpty)
        #expect(plan.startTime == "17:30")
        #expect(plan.remindBeforeMin == 30)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 8)
        #expect(defaults.integer(forKey: SyncEngine.contractVersionKey) == SyncEngine.contractVersion)
        try await engine.sync()
        #expect(api.requests.map(\.cursor) == [0, 7, 8])   // once only
    }

    @Test func aFreshStoreOnlyRecordsTheContractVersion() async throws {
        let defaults = makeDefaults()
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 3, hasMore: false, changes: [], rejected: [])])
        try await SyncEngine(context: try makeContext(), api: api, defaults: defaults).sync()
        #expect(api.requests.map(\.cursor) == [0])
        #expect(defaults.integer(forKey: SyncEngine.contractVersionKey) == SyncEngine.contractVersion)
    }

    @Test func aDuplicateRejectionOfASetWithoutAPromptIsKept() async throws {
        let context = try makeContext()
        let set = GTGSet(programId: UUID(), exerciseId: "pullups", reps: 5, status: .done, at: t0)
        context.insert(set)
        try context.save()
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [
            SyncRejection(table: "gtg_sets", id: set.syncId, reason: "duplicate: program_id,prompt_at already used by x"),
        ])])
        try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(try context.fetchCount(FetchDescriptor<GTGSet>()) == 1)
        #expect(LocalStore.rejectedChanges(context) == 1)
    }

    @Test func notificationsSentAsAJSONStringAreRead() throws {
        let context = try makeContext()
        let settings = UserSettings(id: UUIDv7.make())
        context.insert(settings)
        var row = settings.toRow()
        row["updated_at"] = .string(iso(t0.addingTimeInterval(60)))
        row["notifications"] = .string(#"{"gtg":{"pause_lead_h":6}}"#)
        try UserSettings.apply(row: row, in: context)
        #expect(settings.notificationPrefs.gtgPauseLeadH == 6)
    }

    // MARK: Rest timer

    @Test func aRestShownByTheLiveActivityIsTakenBackAfterARelaunch() {
        let running = RestTimerState.restored(endsAt: t0.addingTimeInterval(60), pausedRemaining: nil, totalSeconds: 90, now: t0)
        #expect(running.isRunning(at: t0))
        #expect(running.remaining(at: t0) == 60)
        #expect(running.progress(at: t0) > 0.3)
        let paused = RestTimerState.restored(endsAt: nil, pausedRemaining: 42, totalSeconds: 90, now: t0)
        #expect(paused.isPaused)
        #expect(paused.remaining(at: t0.addingTimeInterval(500)) == 42)
        #expect(RestTimerState.restored(endsAt: t0.addingTimeInterval(-1), pausedRemaining: nil, totalSeconds: 90, now: t0) == .idle)

        let presenter = RecordingPresenter()
        var now = t0
        let timer = RestTimerController(presenter: presenter, clock: { now })
        timer.restore(running, detail: "Next: Bench")
        #expect(timer.isRunning)
        #expect(presenter.events.isEmpty)   // the rest-over notification from before the relaunch is still pending
        now = t0.addingTimeInterval(5)
        timer.togglePause()
        #expect(timer.state.isPaused)
        #expect(presenter.events == ["cancel"])
        timer.restore(paused, detail: "")   // only an idle timer adopts
        #expect(timer.state.remaining(at: now) == 55)
    }

    @Test func settingsChangesReachThePendingRestAlert() {
        let presenter = RecordingPresenter()
        let timer = RestTimerController(presenter: presenter, clock: { t0 })
        timer.start(seconds: 90, detail: "Bench")
        timer.refreshAlert()   // the presenter re-reads the settings: off removes it, on schedules it again
        #expect(presenter.events == ["show 90 Bench", "show 90 Bench"])
        timer.skip()
        timer.refreshAlert()
        #expect(presenter.events.suffix(2) == ["cancel", "cancel"])
    }

    // MARK: Permission explanation

    @Test func onlyTheTopPrimerHostPresentsAndBlockersHoldItBack() {
        let service = NotificationPermissionService(center: FakeGTGCenter(), defaults: makeDefaults(), readsActivities: false)
        let tabs = UUID()
        let sheet = UUID()
        let cover = UUID()
        service.pushPrimerHost(tabs, presents: true)
        #expect(service.presentsPrimer(tabs))
        service.pushPrimerHost(sheet, presents: false)   // e.g. "Time and reminder…", which asks and then closes
        #expect(!service.presentsPrimer(tabs) && !service.presentsPrimer(sheet))
        service.popPrimerHost(sheet)
        #expect(service.presentsPrimer(tabs))
        service.pushPrimerHost(cover, presents: true)    // the live workout
        #expect(service.presentsPrimer(cover) && !service.presentsPrimer(tabs))
        service.pushPrimerHost(tabs, presents: true)     // the tab view appears again when the cover closes
        service.popPrimerHost(cover)
        #expect(service.presentsPrimer(tabs))
    }
}
