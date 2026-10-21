import Foundation
import Testing
@testable import Eddy

/// Settings → Data → Sync now: runs a real sync and reports when it last succeeded or why it failed.
@MainActor
struct SyncNowTests {
    @Test func syncNowRunsASyncAndRecordsWhen() async throws {
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        #expect(app.lastSyncedAt == nil)
        await app.syncNow()
        #expect(api.requests.count == 1)
        #expect(app.isSyncing == false)
        #expect(app.lastSyncError == nil)
        let at = try #require(app.lastSyncedAt)
        #expect(abs(at.timeIntervalSinceNow) < 5)
    }

    /// Start's best-effort pull: a sync that finishes in time is the same sync; one that fails (offline) still returns.
    @Test func syncNowWithATimeoutRunsTheSyncAndNeverThrows() async {
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        await app.syncNow(timeout: 3)
        #expect(api.requests.count == 1)
        #expect(app.lastSyncError == nil)

        let offline = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: FakeSyncAPI(responses: []))
        await offline.syncNow(timeout: 3)
        #expect(offline.lastSyncError != nil)
        #expect(offline.isSyncing == false)
    }

    /// A sync that is slower than the timeout: the caller gets control back early, and the sync still finishes.
    @Test func syncNowWithATimeoutReturnsEarlyAndTheSlowSyncStillCompletes() async {
        let gated = GatedSyncAPI(FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])]))
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: gated)
        await app.syncNow(timeout: 0.2)          // the fake holds the request until opened
        #expect(gated.isWaiting)
        #expect(app.lastSyncedAt == nil)
        gated.open()
        while app.lastSyncedAt == nil { await Task.yield() }
        #expect(app.lastSyncError == nil)
        #expect(gated.inner.requests.count == 1)
    }

    @Test func failedSyncReportsAReadableErrorAndKeepsTheLastSuccess() async {
        let api = FakeSyncAPI(responses: [])                          // throws APIError.transport
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        await app.syncNow()
        #expect(api.requests.count == 1)
        #expect(app.lastSyncedAt == nil)
        #expect(app.lastSyncError == "Couldn't sync. Check your connection and try again.")
    }

    @Test func lastSyncedSurvivesARelaunch() async {
        let defaults = makeDefaults()
        let first = AppModel(uiTesting: true, defaults: defaults,
                             syncAPI: FakeSyncAPI(responses: [SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])]))
        await first.syncNow()
        let second = AppModel(uiTesting: true, defaults: defaults, syncAPI: FakeSyncAPI(responses: []))
        #expect(second.lastSyncedAt != nil)
    }

    @Test func statusText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SyncStatusText.describe(lastSyncedAt: nil, now: now) == "Never synced")
        #expect(SyncStatusText.describe(lastSyncedAt: now.addingTimeInterval(-20), now: now) == "Synced just now")
        #expect(SyncStatusText.describe(lastSyncedAt: now.addingTimeInterval(-300), now: now).hasPrefix("Synced 5"))
    }

    /// perf M3: launch calls refresh from sign-in, activation and the Health import at once: one runs.
    @Test func launchTriggersShareOneRefresh() async {
        let ok = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
        let api = FakeSyncAPI(responses: [ok, ok, ok, ok])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        async let signIn: Void = app.refresh()
        async let activation: Void = app.refresh()
        _ = await (signIn, activation)
        #expect(app.refreshesRun == 1)
        await app.refresh()                          // moments later: stands down
        #expect(app.refreshesRun == 1)
        #expect(api.requests.count == 1)

        await app.syncNow()                          // pull to refresh always runs
        #expect(app.refreshesRun == 2)
        await app.refresh(afterLocalChange: true)    // so does a push after an edit
        #expect(app.refreshesRun == 3)
        #expect(api.requests.count == 3)
    }
}
