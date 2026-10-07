import Foundation
import Synchronization
import Testing
import UIKit
@testable import Eddy

/// Records background-task assertions; `expire()` plays iOS saying the time is up.
@MainActor
final class FakeBackgroundTasks: BackgroundTaskAsserting {
    private(set) var begun: [String] = []
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private var expirations: [Int: @MainActor @Sendable () -> Void] = [:]
    private var next = 1

    var open: Int { begun.count - ended.count }

    func begin(name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        begun.append(name)
        let id = next
        next += 1
        expirations[id] = expiration
        return UIBackgroundTaskIdentifier(rawValue: id)
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {
        ended.append(identifier)
        expirations[identifier.rawValue] = nil
    }

    func expireAll() {
        for expiration in expirations.values { expiration() }
    }
}

/// Holds every request until cancelled (a dead connection in the background); `requests` counts the attempts.
final class HangingSyncAPI: SyncAPI {
    private let state = Mutex<Int>(0)
    var requests: Int { state.withLock { $0 } }

    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        state.withLock { $0 += 1 }
        let stream = AsyncStream<Never> { _ in }
        for await _ in stream {}   // ends only when the task is cancelled
        throw CancellationError()
    }
}

/// Battery and background launches: a notification action or Live Activity button returns to iOS after the local write
/// and the reschedule; the push runs after it under a background-task assertion, cancelled when the time is up.
@MainActor
struct BackgroundWorkTests {
    private static let ok = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])

    private func todaysPlan(_ app: AppModel) throws -> PlannedWorkout {
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let plan = PlannedWorkout(date: TodayPlanner.localDateString(.now, timeZone: app.timeZone), name: "Pull", docData: doc)
        app.context.insert(plan)
        try app.context.save()
        return plan
    }

    /// "Skip today" from the lock screen: saved and rescheduled before the action returns, pushed after it under an
    /// assertion, which ends when the push is done.
    @Test func aReminderSkipReturnsBeforeTheNetworkAndPushesUnderAnAssertion() async throws {
        let gated = GatedSyncAPI(FakeSyncAPI(responses: Array(repeating: Self.ok, count: 4)))
        let tasks = FakeBackgroundTasks()
        let center = FakeGTGCenter()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center, syncAPI: gated)
        app.backgroundTasks = tasks
        let plan = try todaysPlan(app)

        await app.skipPlansFromReminder([plan.id])

        // Returned with the skip saved and the reschedule done, while the push is still waiting on the server.
        #expect(plan.statusValue == .skipped)
        #expect(app.notifications.reschedulesRun == 1)
        #expect(tasks.open >= 1)
        while !gated.isWaiting { await Task.yield() }
        gated.open()
        await app.backgroundWorkSettled()
        #expect(tasks.open == 0)
        #expect(gated.inner.requests.contains { $0.changes.contains {
            $0.table == "planned_workouts" && $0.row.string("id") == plan.id.wireString && $0.row.string("status") == "skipped"
        } })
    }

    /// A GTG "Done" from a notification (or the Live Activity's "+N"): `afterLog` returns before any request.
    @Test func aGTGLogReschedulesAndReturnsWithoutWaitingForThePush() async {
        let api = HangingSyncAPI()
        let tasks = FakeBackgroundTasks()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter(), syncAPI: api)
        app.backgroundTasks = tasks

        await app.syncAfterGTGLog()          // the server never answers, and this still returns

        #expect(app.notifications.reschedulesRun == 1)
        #expect(tasks.begun.count == 1)
        #expect(tasks.open == 1)
        tasks.expireAll()                    // iOS: time is up
        await app.backgroundWorkSettled()
        #expect(tasks.open == 0)
        #expect(app.isSyncing == false)
        // Cancelled, not failed: Settings shows no error, and the set stays queued for the next sync.
        #expect(app.lastSyncError == nil)
    }

    /// The expiration cancels the sync in flight: no request hangs on after iOS asked the app to stop.
    @Test func expiryCancelsTheSyncInFlightAndEndsTheAssertionOnce() async {
        let api = HangingSyncAPI()
        let tasks = FakeBackgroundTasks()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        app.backgroundTasks = tasks
        let push = app.pushInBackground(reason: "test")
        while api.requests == 0 { await Task.yield() }
        tasks.expireAll()
        await push.value
        #expect(tasks.ended.count == 1)      // ended by the expiration, not again when the work stopped
        #expect(api.requests == 1)
        #expect(app.isSyncing == false)
    }

    /// BGAppRefresh cut short by iOS: the sync is cancelled, the local reschedule still runs.
    @Test func aCancelledAppRefreshStopsTheSyncAndStillReschedules() async {
        let api = HangingSyncAPI()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter(), syncAPI: api)
        app.appIsInForeground = { false }
        let refresh = Task { await app.handleAppRefresh() }
        while api.requests == 0 { await Task.yield() }
        refresh.cancel()
        await refresh.value
        #expect(app.isSyncing == false)
        #expect(app.lastSyncError == nil)
        #expect(app.notifications.reschedulesRun == 1)
    }

    /// BGAppRefresh is background-scoped: one sync request, no photo upload or recovery fetch.
    @Test func anAppRefreshOnlySyncs() async {
        let api = FakeSyncAPI(responses: [Self.ok, Self.ok])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter(), syncAPI: api)
        app.appIsInForeground = { false }
        await app.handleAppRefresh()
        #expect(api.requests.count == 1)
        #expect(app.photoUploadPasses == 0)
        #expect(app.recoveryRefreshes == 0)
        #expect(app.lastRefreshScope == .background)
    }

    /// Signed out, or with nothing that needs it, the app stops asking iOS to wake it.
    @Test func backgroundRefreshIsOnlyAskedForWhileSomethingNeedsIt() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        let store = SettingsStore(context: app.context, userId: try #require(app.auth.userId))
        try store.setNotificationPrefs { $0.workoutReminders = false; $0.planReady = false }
        #expect(app.needsBackgroundRefresh == false)
        app.context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5))
        try app.context.save()
        #expect(app.needsBackgroundRefresh == true)
        app.auth.signOut()
        #expect(app.needsBackgroundRefresh == false)
    }
}
