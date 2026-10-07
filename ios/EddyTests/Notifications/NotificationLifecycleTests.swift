import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct NotificationLifecycleTests {
    /// Finding: the signature hashed the prefs JSON, and `Data`'s hash only reads its length and first 80 bytes, so
    /// a synced change further into the ~600-byte object (e.g. the GTG horizon) never triggered a reschedule.
    @Test func aChangeAnywhereInTheNotificationPrefsChangesTheSignature() {
        let json = #"{"v":1,"enabled":true,"workout_reminders":{"enabled":true,"snooze_min":15},"gtg":{"horizon_h":HH}}"#
        let before = UserSettings(id: UUID())
        before.notifications = Data(json.replacingOccurrences(of: "HH", with: "72").utf8)
        let after = UserSettings(id: before.id)
        after.notifications = Data(json.replacingOccurrences(of: "HH", with: "48").utf8)
        #expect(before.notifications.count == after.notifications.count)
        #expect(before.notifications.prefix(80) == after.notifications.prefix(80))

        #expect(NotificationLifecycleModifier.settingsSignature([before]) != NotificationLifecycleModifier.settingsSignature([after]))
    }
}
