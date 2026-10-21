import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Settings › Strava: what is shown on the home feed per kind of activity (`preferences.strava_visibility`).
@MainActor
struct StravaVisibilityTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000d")!

    private func store(_ preferences: String? = nil) throws -> SettingsStore {
        let store = SettingsStore(context: try makeContext(), userId: userId, clock: { t0 })
        if let preferences { try store.update { $0.preferences = Data(preferences.utf8) } }
        try store.update { $0.needsSync = false }
        return store
    }

    @Test func visibilityWritesPreferencesStravaVisibility() throws {
        let store = try store(#"{"track_rir":true,"future_key":{"a":[1]},"strava_visibility":{"gtg":"off","future_kind":"hidden"}}"#)
        try store.setStravaVisibility(.hidden, for: .mobility)
        let s = try store.settings()
        // Written under preferences.strava_visibility, keeping the other kinds, unknown kinds and unknown keys.
        #expect(s.toRow()["preferences"] == .object([
            "track_rir": .bool(true),
            "future_key": .object(["a": .array([.number(1)])]),
            "strava_visibility": .object(["gtg": .string("off"), "future_kind": .string("hidden"), "mobility": .string("hidden")]),
        ]))
        #expect(s.stravaVisibility(for: .mobility) == .hidden)
        #expect(s.stravaVisibility(for: .gtg) == .off)
        #expect(s.stravaVisibility(for: .strength) == .feed)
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
        let store = try store(#"{"strava_visibility":{"strength":"private","mobility":3,"gtg":"hidden"}}"#)
        let s = try store.settings()
        #expect(s.stravaVisibility(for: .strength) == .feed)
        #expect(s.stravaVisibility(for: .mobility) == .feed)
        #expect(s.stravaVisibility(for: .gtg) == .hidden)
    }

    @Test func copy() {
        #expect(StravaVisibility.allCases.map(\.title) == ["Show in feed", "Hide from home feed", "Don't upload"])
        #expect(StravaUploadKind.allCases.map(\.title) == ["Workouts", "Mobility and stretching", "Grease the groove"])
        #expect(StravaSettingsSection.visibilityFooter == "Who can see your activities follows your Strava privacy setting.")
    }
}
