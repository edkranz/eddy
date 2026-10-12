import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Settings › Workout "Hold countdown": 5 s unless set, in the synced `user_settings.preferences.hold_countdown_s`.
@MainActor
struct HoldCountdownSettingTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000b")!

    @Test func fiveSecondsByDefaultAndStoredInSyncedPreferences() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        #expect(try store.settings().holdCountdownS == 5)
        #expect(SettingsSnapshot().holdCountdownS == 5)
        try store.setHoldCountdownS(10)
        let s = try store.settings()
        #expect(s.holdCountdownS == 10)
        #expect(SettingsSnapshot(s).holdCountdownS == 10)
        #expect(s.needsSync)
        #expect(s.toRow()["preferences"] == .object(["hold_countdown_s": .number(10)]))
        try store.setHoldCountdownS(0)   // off
        #expect(try store.settings().holdCountdownS == 0)
    }

    @Test func keepsOtherPreferences() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.preferences = Data(#"{"coach_notes":"x","future_key":{"a":1}}"#.utf8) }
        try store.setHoldCountdownS(8)
        let prefs = try store.settings().toRow()["preferences"]
        #expect(prefs == .object(["coach_notes": .string("x"), "future_key": .object(["a": .number(1)]),
                                  "hold_countdown_s": .number(8)]))
    }

    /// Written out of range (or by another client), it is read back within 0–30 whole seconds.
    @Test func clampsToTheRange() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.setHoldCountdownS(99)
        #expect(try store.settings().toRow()["preferences"] == .object(["hold_countdown_s": .number(30)]))
        try store.update { $0.preferences = Data(#"{"hold_countdown_s":-3}"#.utf8) }
        #expect(try store.settings().holdCountdownS == 0)
        try store.update { $0.preferences = Data(#"{"hold_countdown_s":7.6}"#.utf8) }
        #expect(try store.settings().holdCountdownS == 8)
        try store.update { $0.preferences = Data(#"{"hold_countdown_s":1e300}"#.utf8) }
        #expect(try store.settings().holdCountdownS == 30)
        try store.update { $0.preferences = Data(#"{"hold_countdown_s":"5"}"#.utf8) }
        #expect(try store.settings().holdCountdownS == 5)   // not a number: the default
    }
}
