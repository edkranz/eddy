import Foundation
import SwiftData
import Testing
@testable import Eddy

/// A reinstalled app starts with a placeholder settings row (defaults, never seen by the server). It must not replace
/// the account's real settings: it is not pushed before the first download is done, and the real row is merged under it.
@MainActor
struct ReinstallSettingsTests {
    let userId = UUIDv7.make()

    /// The account's row on the server, edited before the reinstall.
    func serverRow() -> Row {
        let real = UserSettings(id: userId, createdAt: t0, updatedAt: t0)
        real.birthYear = 1985
        real.barKg = 15
        real.preferences = Data(#"{"coach_notes":"Shoulder first","strava_visibility":{"run":"hidden"}}"#.utf8)
        real.notifications = Data(#"{"v":1,"enabled":true,"gtg":{"snooze_min":25}}"#.utf8)
        var row = real.toRow()
        row["server_seq"] = .number(7)
        return row
    }

    func page(cursor: Int, hasMore: Bool = false, _ changes: [SyncChange] = []) -> SyncResponse {
        SyncResponse(cursor: cursor, hasMore: hasMore, changes: changes, rejected: [])
    }

    func object(_ data: Data) throws -> [String: JSONValue] {
        try #require(try JSONDecoder().decode(JSONValue.self, from: data).objectValue)
    }

    @Test func aFailedFirstDownloadUploadsNoSettings() async throws {
        let context = try makeContext()
        try SettingsStore(context: context, userId: userId).setTracksRIR(true)
        let api = FakeSyncAPI(responses: [])
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())
        await #expect(throws: APIError.self) { try await engine.sync() }
        #expect(api.requests.map(\.changes.count) == [0])
        #expect(try UserSettings.find(id: userId, in: context)?.needsSync == true)   // the edit still waits to go up
    }

    @Test func settingsGoUpOnlyAfterTheLastPageAndKeepTheServersValues() async throws {
        let context = try makeContext()
        try SettingsStore(context: context, userId: userId).setTracksRIR(true)
        let api = FakeSyncAPI(responses: [
            page(cursor: 5, hasMore: true),
            page(cursor: 7, [SyncChange(table: "user_settings", row: serverRow())]),
            page(cursor: 8),
        ])
        try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()

        #expect(api.requests.map { $0.changes.map(\.table) } == [[], [], ["user_settings"]])
        let sent = try #require(api.requests.last?.changes.first?.row)
        #expect(sent["bar_kg"] == .number(15))
        #expect(sent["birth_year"] == .number(1985))
        let prefs = try #require(sent["preferences"]?.objectValue)
        #expect(prefs["coach_notes"] == .string("Shoulder first"))
        #expect(prefs["track_rir"] == .bool(true))
        #expect(try UserSettings.find(id: userId, in: context)?.needsSync == false)
    }

    @Test func settingsStillGoUpWhenTheServerHasNoRow() async throws {
        let context = try makeContext()
        try SettingsStore(context: context, userId: userId).setTracksRIR(true)
        let api = FakeSyncAPI(responses: [page(cursor: 5), page(cursor: 6)])
        try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(api.requests.map { $0.changes.map(\.table) } == [[], ["user_settings"]])
    }

    @Test func nestedPreferencesMergeKeyByKey() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId)
        try store.setNotificationPrefs { $0.gtgLiveActivity.toggle() }
        let picked = NotificationPrefs(json: try store.settings().notifications).gtgLiveActivity
        try UserSettings.apply(row: serverRow(), in: context)

        let s = try store.settings()
        #expect(s.notificationPrefs.gtgLiveActivity == picked)
        #expect(s.notificationPrefs.gtgSnoozeMin == 25)      // not reset by the default the edit wrote beside it
        #expect(try object(s.preferences)["strava_visibility"]?.objectValue?["run"] == .string("hidden"))
        #expect(s.needsSync)
    }

    /// Once the server's row has been here, a newer local edit wins as before.
    @Test func aLaterLocalEditStillWinsOverAnOlderServerRow() throws {
        let context = try makeContext()
        try UserSettings.apply(row: serverRow(), in: context)
        let store = SettingsStore(context: context, userId: userId)
        try store.setTracksRIR(true)
        var stale = serverRow()
        stale["bar_kg"] = .number(10)
        try UserSettings.apply(row: stale, in: context)
        #expect(try store.settings().barKg == 15)
        #expect(try store.settings().tracksRIR)
    }
}
