import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct LiveWorkoutIntentTests {
    /// Finding: after a cold background launch for a lock-screen button the permission snapshot was still the
    /// default (no Time Sensitive) until a view refreshed it, so the rest-over alert lost Time Sensitive.
    @Test func anIntentReadsThePermissionsBeforeSchedulingTheRest() async {
        let center = FakeGTGCenter()
        center.timeSensitive = true
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        #expect(app.restAlertConfig().timeSensitive == false)

        await app.toggleRestPause(workoutId: UUID().uuidString)

        #expect(app.restAlertConfig().timeSensitive == true)
    }

    /// Finding: "Start" on a reminder for tomorrow (or a day-before reminder's snooze) started tomorrow's plan now.
    @Test func startFromAReminderOnlyStartsTodaysPlan() async throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        #expect(app.activeSession == nil)
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let today = TodayPlanner.localDateString(.now, timeZone: app.timeZone)
        let plan = PlannedWorkout(date: TodayPlanner.addDays(today, 1), name: "Pull", docData: doc)
        app.context.insert(plan)
        try app.context.save()

        await app.startPlanFromReminder([plan.id], isVariantGroup: false)

        #expect(app.activeSession == nil)
        #expect(plan.statusValue == .planned)
        #expect(app.pendingRoute == .today)
    }

    /// Finding: "Skip today" from the lock screen only queued its sync, so iOS could suspend the app before the skip
    /// reached the server (and Claude, and the other devices).
    @Test func skipFromAReminderPushesTheSkipBeforeReturning() async throws {
        let empty = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
        let api = FakeSyncAPI(responses: Array(repeating: empty, count: 6))
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter(), syncAPI: SlowSyncAPI(api))
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let plan = PlannedWorkout(date: TodayPlanner.localDateString(.now, timeZone: app.timeZone), name: "Pull", docData: doc)
        app.context.insert(plan)
        try app.context.save()

        await app.skipPlansFromReminder([plan.id])

        #expect(plan.statusValue == .skipped)
        #expect(api.requests.contains { $0.changes.contains { $0.table == "planned_workouts" && $0.row.string("id") == plan.id.wireString && $0.row.string("status") == "skipped" } })
    }

    /// Finding: after a cold launch only the ticked exercise had its "Last:" line; the next set is often another one.
    @Test func resumingLoadsLastTimeForEveryExercise() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        let context = app.context
        let start = Date.now.addingTimeInterval(-7 * 86_400)
        let last = Workout(name: "Push", startedAt: start, endedAt: start.addingTimeInterval(3600))
        context.insert(last)
        for (i, id) in ["bench", "ohp"].enumerated() {
            let wex = WorkoutExercise(workoutId: last.id, exerciseId: id, sort: i)
            context.insert(wex)
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: 0, weightKg: 60, reps: 8, completedAt: start))
        }
        let live = Workout(name: "Push", startedAt: .now)
        context.insert(live)
        for (i, id) in ["bench", "ohp"].enumerated() {
            let wex = WorkoutExercise(workoutId: live.id, exerciseId: id, sort: i)
            context.insert(wex)
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: 0))
        }
        try context.save()

        app.resumeLiveWorkout(WorkoutSession(workout: live, context: context))

        #expect(app.activityPrevious["bench"]?.map(\.weightKg) == [60])
        #expect(app.activityPrevious["ohp"]?.map(\.weightKg) == [60])
    }
}

/// A server that takes a moment to answer, like a real one.
final class SlowSyncAPI: SyncAPI {
    let inner: FakeSyncAPI
    init(_ inner: FakeSyncAPI) { self.inner = inner }

    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        try await Task.sleep(for: .milliseconds(300))
        return try await inner.sync(request)
    }
}
