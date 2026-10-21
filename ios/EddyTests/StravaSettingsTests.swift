import AuthenticationServices
import Foundation
import SwiftData
import Testing
@testable import Eddy

actor MockStravaAPI: StravaAPI {
    var status = StravaStatus(available: true, connected: false, athleteName: nil, connectedAt: nil, needsReconnect: false)
    var statusError: Error?
    var connectError: Error?
    var disconnectError: Error?
    private(set) var statusCalls: [Bool] = []
    private(set) var disconnects = 0

    func set(status: StravaStatus) { self.status = status }
    func set(statusError: Error?) { self.statusError = statusError }
    func set(connectError: Error?) { self.connectError = connectError }
    func set(disconnectError: Error?) { self.disconnectError = disconnectError }

    func stravaStatus(refresh: Bool) async throws -> StravaStatus {
        statusCalls.append(refresh)
        if let statusError { throw statusError }
        return status
    }

    func stravaConnectURL() async throws -> URL {
        if let connectError { throw connectError }
        return URL(string: "https://strava.eddy.au/connect?ticket=t")!
    }

    func stravaDisconnect() async throws {
        if let disconnectError { throw disconnectError }
        disconnects += 1
        status = StravaStatus(available: true, connected: false, athleteName: nil, connectedAt: nil, needsReconnect: false)
    }
}

private let connectedEddie = StravaStatus(available: true, connected: true, athleteName: "Eddie",
                                          connectedAt: "2026-10-08T00:00:00.000Z", needsReconnect: false)

struct StravaCallbackTests {
    @Test func parsesAConnectedCallbackWithoutKeepingItsParameters() {
        #expect(StravaCallback.parse(URL(string: "eddy://strava/connected?status=connected&athlete=12345&name=Eddie")!) == .connected)
        #expect(StravaCallback.parse(URL(string: "eddy://strava/connected?status=connected")!) == .connected)
    }

    @Test func parsesErrorReasons() {
        #expect(StravaCallback.parse(URL(string: "eddy://strava/connected?status=error&reason=denied")!) == .failed(reason: "denied"))
        #expect(StravaCallback.parse(URL(string: "eddy://strava/connected?status=error")!) == .failed(reason: "unknown"))
        #expect(StravaCallback.message(forReason: "denied") == "Strava access wasn't allowed.")
        #expect(StravaCallback.message(forReason: "missing_scope") == "Allow Eddy to upload activities, then try again.")
        #expect(StravaCallback.message(forReason: "exchange_failed") == "Couldn't connect Strava. Try again.")
    }

    @Test func ignoresOtherURLs() {
        #expect(StravaCallback.parse(URL(string: "https://strava.eddy.au/connected?status=connected")!) == nil)
        #expect(StravaCallback.parse(URL(string: "eddy://other/connected?status=connected")!) == nil)
        #expect(StravaCallback.parse(URL(string: "eddy://strava/elsewhere?status=connected")!) == nil)
        #expect(StravaCallback.parse(URL(string: "eddy://strava/connected")!) == nil)
    }

    @Test func decodesTheServerStatus() throws {
        let json = #"{"available":true,"connected":true,"athlete_name":"Eddie","connected_at":"2026-10-08T00:00:00.000Z","needs_reconnect":true}"#
        let status = try JSONDecoder().decode(StravaStatus.self, from: Data(json.utf8))
        #expect(status == StravaStatus(available: true, connected: true, athleteName: "Eddie",
                                       connectedAt: "2026-10-08T00:00:00.000Z", needsReconnect: true))
        let off = try JSONDecoder().decode(StravaStatus.self, from: Data(
            #"{"available":false,"connected":false,"athlete_name":null,"connected_at":null,"needs_reconnect":false}"#.utf8))
        #expect(off.available == false)
    }

    @Test func endpointsHitTheStravaRoutes() {
        #expect(Endpoints.stravaStatus(refresh: false).path == "/v1/strava")
        #expect(Endpoints.stravaStatus(refresh: false).query.isEmpty)
        #expect(Endpoints.stravaStatus(refresh: true).query == [URLQueryItem(name: "refresh", value: "1")])
        #expect(Endpoints.stravaConnect().method == .post)
        #expect(Endpoints.stravaConnect().path == "/v1/strava/connect")
        #expect(Endpoints.stravaDisconnect().method == .delete)
        #expect(Endpoints.stravaDisconnect().path == "/v1/strava/link")
    }
}

@MainActor
struct StravaSettingsModelTests {
    @Test func loadsTheStatusOnceWithoutRefreshing() async {
        let api = MockStravaAPI()
        let model = StravaSettingsModel(api: api)
        #expect(model.phase == .loading)
        await model.load()
        #expect(model.phase == .disconnected)
        #expect(await api.statusCalls == [false])
    }

    @Test func showsTheConnectedAthleteAndReconnectState() async {
        let api = MockStravaAPI()
        var status = connectedEddie
        status.needsReconnect = true
        await api.set(status: status)
        let model = StravaSettingsModel(api: api)
        await model.load()
        #expect(model.phase == .connected)
        #expect(model.connectedLabel == "Connected as Eddie")
        #expect(model.needsReconnect)
    }

    @Test func unavailableWhenTheServerCantReachStravaOrTheLoadFails() async {
        let api = MockStravaAPI()
        await api.set(status: StravaStatus(available: false, connected: false, athleteName: nil, connectedAt: nil, needsReconnect: false))
        let model = StravaSettingsModel(api: api)
        await model.load()
        #expect(model.phase == .unavailable)

        let offline = MockStravaAPI()
        await offline.set(statusError: APIError.transport("offline"))
        let failed = StravaSettingsModel(api: offline)
        await failed.load()
        #expect(failed.phase == .unavailable)
        #expect(failed.errorMessage == "Couldn't check Strava. Check your connection and try again.")
    }

    @Test func connectOpensTheGatewayURLThenRefreshesTheStatus() async {
        let api = MockStravaAPI()
        let model = StravaSettingsModel(api: api)
        await model.load()
        var opened: URL?
        await api.set(status: connectedEddie)
        await model.connect { url in
            opened = url
            return URL(string: "eddy://strava/connected?status=connected&athlete=1&name=Eddie")!
        }
        #expect(opened?.absoluteString == "https://strava.eddy.au/connect?ticket=t")
        #expect(model.phase == .connected)
        #expect(model.connectedLabel == "Connected as Eddie")
        #expect(model.errorMessage == nil)
        #expect(await api.statusCalls == [false, true])   // the refresh after the callback skips the server's cache
    }

    @Test func theServerNotTheCallbackSaysWhoIsConnected() async {
        let api = MockStravaAPI()
        let model = StravaSettingsModel(api: api)
        await model.load()
        await api.set(status: connectedEddie)
        await model.connect { _ in URL(string: "eddy://strava/connected?status=connected&athlete=666&name=Mallory")! }
        #expect(model.connectedLabel == "Connected as Eddie")
    }

    @Test func aConnectedCallbackTheServerDoesNotConfirmChangesNothing() async {
        let api = MockStravaAPI()
        let model = StravaSettingsModel(api: api)
        await model.load()
        // A forged or premature callback: the server still says disconnected.
        await model.connect { _ in URL(string: "eddy://strava/connected?status=connected&athlete=1&name=Ed")! }
        #expect(model.phase == .disconnected)
        #expect(await api.statusCalls == [false, true])

        await api.set(statusError: APIError.transport("offline"))
        await model.connect { _ in URL(string: "eddy://strava/connected?status=connected&athlete=1&name=Ed")! }
        #expect(model.phase == .disconnected)
        #expect(model.errorMessage == "Couldn't check Strava. Check your connection and try again.")
    }

    @Test func showsTheGatewayReasonWhenConsentFails() async {
        let model = StravaSettingsModel(api: MockStravaAPI())
        await model.load()
        await model.connect { _ in URL(string: "eddy://strava/connected?status=error&reason=denied")! }
        #expect(model.phase == .disconnected)
        #expect(model.errorMessage == "Strava access wasn't allowed.")
    }

    @Test func aMissingPermissionShowsTheReasonAndTheServerReconnectState() async {
        let api = MockStravaAPI()
        let model = StravaSettingsModel(api: api)
        await model.load()
        var linked = connectedEddie
        linked.needsReconnect = true
        await api.set(status: linked)
        await model.connect { _ in URL(string: "eddy://strava/connected?status=error&reason=missing_scope")! }
        #expect(model.errorMessage == "Allow Eddy to upload activities, then try again.")
        #expect(model.phase == .connected)
        #expect(model.needsReconnect)
    }

    @Test func cancellingTheSheetIsNotAnError() async {
        let model = StravaSettingsModel(api: MockStravaAPI())
        await model.load()
        await model.connect { _ in throw ASWebAuthenticationSessionError(.canceledLogin) }
        #expect(model.errorMessage == nil)
        #expect(model.isWorking == false)
    }

    @Test func connectFailureFromTheServerIsShown() async {
        let api = MockStravaAPI()
        await api.set(connectError: APIError.server(status: 503, code: "strava_unavailable", message: "Strava is not available right now."))
        let model = StravaSettingsModel(api: api)
        await model.load()
        await model.connect { _ in Issue.record("must not open a browser"); return URL(string: "eddy://x")! }
        #expect(model.errorMessage == "Couldn't connect Strava. Strava is not available right now.")
    }

    @Test func disconnectReturnsToTheConnectState() async {
        let api = MockStravaAPI()
        await api.set(status: connectedEddie)
        let model = StravaSettingsModel(api: api)
        await model.load()
        await model.disconnect()
        #expect(model.phase == .disconnected)
        #expect(await api.disconnects == 1)

        await api.set(status: connectedEddie)
        await model.load()
        await api.set(disconnectError: APIError.transport("offline"))
        await model.disconnect()
        #expect(model.phase == .connected)
        #expect(model.errorMessage == "Couldn't disconnect Strava. Check your connection and try again.")
    }
}

/// "Upload workouts automatically" lives in the synced `user_settings.preferences.strava_auto_upload`, on by default.
@MainActor
struct StravaAutoUploadPreferenceTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000b")!

    @Test func onByDefaultAndSyncedWithOtherKeysKept() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        #expect(try store.settings().stravaAutoUpload)
        try store.update { $0.preferences = Data(#"{"coach_notes":"x","future_key":{"a":1}}"#.utf8) }
        try store.setStravaAutoUpload(false)
        let s = try store.settings()
        #expect(s.stravaAutoUpload == false)
        #expect(s.needsSync)
        #expect(s.toRow()["preferences"] == .object([
            "coach_notes": .string("x"), "future_key": .object(["a": .number(1)]), "strava_auto_upload": .bool(false),
        ]))
        try store.setStravaAutoUpload(true)
        #expect(try store.settings().stravaAutoUpload)
    }
}

/// Strava visibility per kind (#27 - Strava visibility per type) lives in the synced
/// `user_settings.preferences.strava_visibility`, one key per kind; a kind left out shows in the feed.
@MainActor
struct StravaVisibilityPreferenceTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000c")!

    private func store(_ preferences: String? = nil) throws -> SettingsStore {
        let store = SettingsStore(context: try makeContext(), userId: userId, clock: { t0 })
        if let preferences { try store.update { $0.preferences = Data(preferences.utf8) } }
        try store.update { $0.needsSync = false }
        return store
    }

    @Test func everyKindShowsInTheFeedByDefault() throws {
        let s = try store().settings()
        #expect(StravaKind.allCases.map { s.stravaVisibility($0) } == [.feed, .feed, .feed, .feed])
        #expect(StravaKind.allCases.map(\.rawValue) == ["strength", "mobility", "max_test", "gtg"])
    }

    @Test func visibilityWritesPreferencesStravaVisibility() throws {
        let store = try store(
            #"{"track_rir":true,"future_key":{"a":[1]},"strava_visibility":{"strength":"off","gtg":"off","future_kind":"hidden"}}"#)
        try store.setStravaVisibility(.hidden, for: .mobility)
        try store.setStravaVisibility(.off, for: .maxTest)
        let s = try store.settings()
        // Written under preferences.strava_visibility, keeping the other kinds, unknown kinds and unknown keys.
        #expect(s.toRow()["preferences"] == .object([
            "track_rir": .bool(true),
            "future_key": .object(["a": .array([.number(1)])]),
            "strava_visibility": .object([
                "strength": .string("off"), "gtg": .string("off"), "future_kind": .string("hidden"),
                "mobility": .string("hidden"), "max_test": .string("off"),
            ]),
        ]))
        #expect(s.stravaVisibility(.mobility) == .hidden)
        #expect(s.stravaVisibility(.maxTest) == .off)
        #expect(s.stravaVisibility(.gtg) == .off)
        #expect(s.stravaVisibility(.strength) == .off)
        #expect(s.needsSync)          // marked for sync
        #expect(s.updatedAt == t0)
    }

    @Test func startsFromNothingAndReplacesABadValue() throws {
        let fresh = try store()
        try fresh.setStravaVisibility(.off, for: .strength)
        #expect(try fresh.settings().toRow()["preferences"] == .object(["strava_visibility": .object(["strength": .string("off")])]))
        let bad = try store(#"{"strava_visibility":"hidden"}"#)
        try bad.setStravaVisibility(.hidden, for: .gtg)
        #expect(try bad.settings().toRow()["preferences"] == .object(["strava_visibility": .object(["gtg": .string("hidden")])]))
    }

    @Test func unknownValuesReadAsFeed() throws {
        let s = try store(#"{"strava_visibility":{"strength":"private","mobility":3,"max_test":null,"gtg":"hidden"}}"#).settings()
        #expect(s.stravaVisibility(.strength) == .feed)
        #expect(s.stravaVisibility(.mobility) == .feed)
        #expect(s.stravaVisibility(.maxTest) == .feed)
        #expect(s.stravaVisibility(.gtg) == .hidden)
    }

    @Test func copy() {
        #expect(StravaVisibility.allCases.map(\.title) == ["Show in feed", "Hide from home feed", "Don't upload"])
        #expect(StravaKind.allCases.map(\.title) == ["Workouts", "Mobility and stretching", "Max tests", "Grease the groove"])
        #expect(StravaSettingsSection.visibilityFooter == "Who can see your activities follows your Strava privacy setting.")
    }
}
