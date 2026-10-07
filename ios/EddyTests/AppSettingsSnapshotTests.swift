import Foundation
import SwiftData
import Testing
@testable import Eddy

/// perf H3: `AppModel.formatter`, `timeZone`, `tracksRIR` and `notificationPrefs` are read from a snapshot that is
/// rebuilt when the settings row is saved, not fetched (and JSON-decoded) on every read.
@MainActor
struct AppSettingsSnapshotTests {
    @Test func readsDoNotFetch() {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        #expect(app.defaultRestS == 90)                      // the seeded row
        let before = app.settingsFetches
        for _ in 0..<200 {
            _ = app.formatter
            _ = app.timeZone
            _ = app.tracksRIR
            _ = app.notificationPrefs
            _ = app.defaultRestS
        }
        #expect(app.settingsFetches == before)
    }

    @Test func savingOtherRowsDoesNotRebuildIt() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        let before = app.settingsFetches
        app.context.insert(Workout(name: "Run", startedAt: t0, endedAt: t0))
        try app.context.save()
        #expect(app.settingsFetches == before)
    }

    @Test func settingsWritesShowAtOnce() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        let store = SettingsStore(context: app.context, userId: try #require(app.auth.userId))
        try store.update { $0.units = UnitSystem.imperial.rawValue; $0.timezone = "Europe/London"; $0.defaultRestS = 150 }
        #expect(app.formatter.system == .imperial)
        #expect(app.timeZone.identifier == "Europe/London")
        #expect(app.defaultRestS == 150)
        try store.setTracksRIR(true)
        #expect(app.tracksRIR)
        try store.setNotificationPrefs { $0.restAdjustS = 30 }
        #expect(app.notificationPrefs.restAdjustS == 30)
    }

    @Test func aSyncPullShowsAtOnce() async throws {
        let userId = UITestSeeder.userId
        var row = UserSettings(id: userId, units: .imperial, timezone: "America/New_York").toRow()
        row["updated_at"] = .string(ISO8601.string(from: .now.addingTimeInterval(60)))
        row["server_seq"] = .number(5)
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 5, hasMore: false,
                                                       changes: [SyncChange(table: "user_settings", row: row)], rejected: [])])
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), syncAPI: api)
        #expect(app.formatter.system == .metric)
        await app.syncNow()
        #expect(app.formatter.system == .imperial)
        #expect(app.timeZone.identifier == "America/New_York")
    }

    /// The default row is created once (launch, sign-in, after a wipe), never by a getter during a view update.
    @Test func gettersNeverInsertTheRow() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        try LocalStore.wipeUserData(app.context)
        app.reloadSettings()
        #expect(app.settings == nil)
        _ = app.formatter
        _ = app.timeZone
        #expect(try app.context.fetchCount(FetchDescriptor<UserSettings>()) == 0)
        #expect(app.settingsSnapshot == SettingsSnapshot())

        app.ensureSettingsRow()
        let row = try #require(app.settings)
        #expect(row.needsSync == false)
        #expect(row.updatedAt == Date(timeIntervalSince1970: 0))
        #expect(app.settingsSnapshot.exists)
    }

    @Test func signOutForgetsTheSnapshot() async throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        try SettingsStore(context: app.context, userId: try #require(app.auth.userId)).setTracksRIR(true)
        #expect(app.tracksRIR)
        await app.signOut()
        #expect(app.tracksRIR == false)
        #expect(app.settingsSnapshot.exists == false)
    }

    /// perf H4: the Today card's redraws and the GTG day activity reuse one loaded schedule input.
    @Test func theGTGScheduleInputIsLoadedOncePerChange() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        let program = GTGProgram(exerciseId: UITestSeeder.benchId, repsPerSet: 5)
        app.context.insert(program)
        try app.context.save()
        let start = app.gtgInputLoads
        for _ in 0..<20 { _ = app.gtgScheduleInput() }
        #expect(app.gtgInputLoads - start == 1)

        app.context.insert(BodyMeasurement(kind: "weight", value: 80, unit: "kg", at: .now))
        try app.context.save()
        _ = app.gtgScheduleInput()
        #expect(app.gtgInputLoads - start == 1)            // not a row the input reads

        app.context.insert(GTGSet(programId: program.id, exerciseId: UITestSeeder.benchId, reps: 5, status: .done, at: .now))
        try app.context.save()
        #expect(app.gtgScheduleInput()?.recentSets.count == 1)
        #expect(app.gtgInputLoads - start == 2)

        app.gtg.guidedSessionStartedAt = .now
        #expect(app.gtgScheduleInput()?.activeWorkoutStartedAt != nil)
        #expect(app.gtgInputLoads - start == 3)
    }
}
