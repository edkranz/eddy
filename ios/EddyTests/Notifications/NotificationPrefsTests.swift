import Foundation
import Testing
@testable import Eddy

@Suite struct NotificationPrefsTests {
    func json(_ s: String) -> Data { Data(s.utf8) }

    @Test func emptyNullAndPartialJSONReadAsDefaults() {
        #expect(NotificationPrefs(json: Data()) == NotificationPrefs())
        #expect(NotificationPrefs(json: json("null")) == NotificationPrefs())
        let partial = NotificationPrefs(json: json(#"{"gtg":{"pause_lead_h":6,"default_window":{"start":"08:00"}}}"#))
        #expect(partial.gtgPauseLeadH == 6)
        #expect(partial.gtgResumeAfterH == 2)
        #expect(partial.gtgDefaultWindow == .init(start: "08:00", end: "17:00", intervalMin: 60))
        #expect(partial.enabled && partial.workoutReminders && partial.planReady && !partial.gtgNotifyPauses)
    }

    /// A finished workout's Live Activity ends with the workout unless the user asks to keep it.
    @Test func theFinishedActivityIsKeptForNoMinutesByDefault() {
        #expect(NotificationPrefs().finishedDismissMin == 0)
        #expect(NotificationPrefs(json: json(#"{"live_workout":{}}"#)).finishedDismissMin == 0)
        #expect(NotificationPrefs(json: json(#"{"live_workout":{"finished_dismiss_min":15}}"#)).finishedDismissMin == 15)
    }

    @Test func outOfRangeOrWrongTypedValuesFallBackToDefaults() {
        let prefs = NotificationPrefs(json: json(#"{"enabled":"yes","gtg":{"pause_lead_h":99,"snooze_min":20,"default_window":{"start":"18:00","end":"10:00"}},"live_workout":{"rest_alert":"loud"}}"#))
        #expect(prefs.enabled)
        #expect(prefs.gtgPauseLeadH == 4)
        #expect(prefs.gtgSnoozeMin == 20)
        #expect(prefs.gtgDefaultWindow == NotificationPrefs.Window())   // inconsistent window: as a whole
        #expect(prefs.restAlert == .sound)
    }

    @Test func mergeWritesEveryKnownKeyAndKeepsUnknownOnes() throws {
        let raw = json(#"{"future":{"x":1},"gtg":{"new_flag":true,"default_window":{"extra":2}}}"#)
        var prefs = NotificationPrefs(json: raw)
        prefs.gtgResumeAfterH = 3
        prefs.restAlert = .silent
        prefs.enabled = false
        let merged = prefs.merged(into: raw)
        let object = try #require(try JSONDecoder().decode(JSONValue.self, from: merged).objectValue)
        #expect(object["future"] == .object(["x": .number(1)]))
        #expect(object["gtg"]?.objectValue?["new_flag"] == .bool(true))
        #expect(object["gtg"]?.objectValue?["default_window"]?.objectValue?["extra"] == .number(2))
        #expect(object["gtg"]?.objectValue?["resume_after_h"] == .number(3))
        #expect(object["live_workout"]?.objectValue?["rest_alert"] == .string("silent"))
        #expect(object["enabled"] == .bool(false))
        #expect(NotificationPrefs(json: merged) == prefs)
    }

    @Test func masterSwitchGatesEveryCategory() {
        var prefs = NotificationPrefs()
        #expect(prefs.schedulesGTG && prefs.schedulesReminders && prefs.sendsPlanReady && prefs.schedulesRestAlert)
        prefs.enabled = false
        #expect(!prefs.schedulesGTG && !prefs.schedulesReminders && !prefs.sendsPlanReady && !prefs.schedulesRestAlert)
        #expect(!prefs.showsWorkoutActivity && !prefs.showsGTGActivity)
        prefs.enabled = true
        prefs.restAlert = .off
        #expect(!prefs.schedulesRestAlert)
    }

    @Test func deliverOnThisDeviceDefaultsToTrue() {
        let defaults = makeDefaults()
        #expect(NotificationDeviceSettings.deliversOnThisDevice(defaults))
        defaults.set(false, forKey: NotificationDeviceSettings.deliverOnThisDeviceKey)
        #expect(!NotificationDeviceSettings.deliversOnThisDevice(defaults))
    }
}

@MainActor
@Suite struct NotificationSettingsStoreTests {
    @Test func setNotificationPrefsTouchesTheRowOnlyWhenSomethingChanged() throws {
        let context = try makeContext()
        let userId = UUIDv7.make()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        let settings = try store.settings()
        try store.setNotificationPrefs { $0.gtgPauseLeadH = 4 }   // the default: no change
        #expect(!settings.needsSync)
        try store.setNotificationPrefs { $0.gtgPauseLeadH = 6 }
        #expect(settings.needsSync)
        #expect(settings.notificationPrefs.gtgPauseLeadH == 6)
        #expect(settings.toRow()["notifications"]?.objectValue?["gtg"]?.objectValue?["pause_lead_h"] == .number(6))
    }
}
