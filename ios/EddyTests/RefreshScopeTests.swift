import Foundation
import Testing
@testable import Eddy

/// Battery: a refresh in the background (BGAppRefresh, a HealthKit delivery, a notification action) runs only the sync
/// and the plan-ready check; the photo upload, the reference delta and the recovery fetch wait for the foreground.
@MainActor
struct RefreshScopeTests {
    private static let ok = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])

    @Test func aForegroundRefreshUploadsPhotosAndFetchesRecovery() async {
        let api = FakeSyncAPI(responses: [Self.ok])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        await app.refresh()
        #expect(app.lastRefreshScope == .full)
        #expect(app.photoUploadPasses == 1)
        #expect(app.recoveryRefreshes == 1)
        #expect(api.requests.count == 1)
    }

    @Test func aBackgroundRefreshOnlySyncs() async {
        let api = FakeSyncAPI(responses: [Self.ok, Self.ok])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        app.appIsInForeground = { false }
        await app.refresh()
        #expect(app.lastRefreshScope == .background)
        #expect(app.photoUploadPasses == 0)
        #expect(app.recoveryRefreshes == 0)
        #expect(api.requests.count == 1)
        #expect(app.lastSyncError == nil)
        #expect(app.lastSyncedAt != nil)

        // A push after a local change in the background (a HealthKit delivery's import) is background-scoped too.
        await app.refresh(afterLocalChange: true)
        #expect(app.lastRefreshScope == .background)
        #expect(app.photoUploadPasses == 0)
        #expect(api.requests.count == 2)
    }

    /// A background refresh moments before the app opens does not stand in for the foreground one: the photos, the
    /// reference and recovery still come.
    @Test func openingTheAppRightAfterABackgroundRefreshStillRunsAFullOne() async {
        let api = FakeSyncAPI(responses: [Self.ok, Self.ok, Self.ok])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        app.appIsInForeground = { false }
        await app.refresh()
        await app.refresh()                        // still in the background: stands down
        #expect(app.refreshesRun == 1)

        app.appIsInForeground = { true }
        await app.refresh()
        #expect(app.refreshesRun == 2)
        #expect(app.lastRefreshScope == .full)
        #expect(app.recoveryRefreshes == 1)
        await app.refresh()                        // and a full one does stand in for the next
        #expect(app.refreshesRun == 2)
    }

    /// The foreground joins a background refresh in flight, then runs its own full one.
    @Test func theForegroundDoesNotSettleForAJoinedBackgroundRefresh() async {
        let gated = GatedSyncAPI(FakeSyncAPI(responses: [Self.ok, Self.ok]))
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: gated)
        app.appIsInForeground = { false }
        async let background: Void = app.refresh()
        while !gated.isWaiting { await Task.yield() }
        app.appIsInForeground = { true }
        async let activation: Void = app.refresh()
        await Task.yield()
        gated.open()
        _ = await (background, activation)
        #expect(app.refreshesRun == 2)
        #expect(app.lastRefreshScope == .full)
        #expect(gated.inner.requests.count == 2)
    }
}
