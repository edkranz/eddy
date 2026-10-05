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
}
