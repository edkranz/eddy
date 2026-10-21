import Foundation

/// The synced notification settings (`user_settings.notifications`, notifications spec §5.1). Stored as raw JSON on
/// `UserSettings`; this value reads it with defaults and writes edits back into the raw object, so keys a newer build
/// added survive. The ranges mirror the server's `NOTIFICATION_RANGES` (backend/src/settings/notifications.ts).
struct NotificationPrefs: Equatable, Sendable {
    enum RestAlert: String, CaseIterable, Sendable {
        case sound, silent, off
    }

    /// The window new GTG programs start with.
    struct Window: Equatable, Sendable {
        var start = "09:00"
        var end = "17:00"
        var intervalMin = 60
    }

    /// Same bounds as the server; the settings screen's steppers use them.
    enum Range {
        static let defaultRemindBeforeMin = 0...1440
        static let reminderSnoozeMin = 5...120
        static let restAlertLeadS = 0...30
        static let restAdjustS = 5...60
        static let finishedDismissMin = 0...240
        static let pauseLeadH = 1...12
        static let resumeAfterH = 0...12
        static let gtgSnoozeMin = 5...60
        static let horizonH = 12...72
        static let windowIntervalMin = 15...480
    }

    /// Master switch (account level).
    var enabled = true

    // workout_reminders
    var workoutReminders = true
    /// Pre-fills the plan editor's reminder; a plan's own `remind_before_min` always wins.
    var defaultRemindBeforeMin = 30
    /// The reminder's "In N min" action.
    var reminderSnoozeMin = 15

    // plan_ready
    var planReady = true

    // max_tests (#16 - Max test reminders)
    /// The Saturday 09:00 reminder when a max test (a lift the athlete opted into, or a GTG program) is due and no weekend
    /// plan covers it.
    var maxTestReminders = true

    // live_workout
    var liveActivity = true
    var restAlert: RestAlert = .sound
    var timeSensitive = true
    /// Seconds before the rest ends that "Rest over" fires.
    var restAlertLeadS = 0
    /// The Live Activity's +/− rest step.
    var restAdjustS = 15
    /// Minutes the finished-workout Live Activity stays on the lock screen; 0 ends it with the workout.
    var finishedDismissMin = 0
    /// A ticked set that beats the exercise's best: a toast in the app, a notification when it was ticked from the
    /// lock screen.
    var personalRecords = true

    // gtg
    var gtgEnabled = true
    var gtgLiveActivity = true
    var gtgShowProgress = true
    var gtgPauseBeforeSessions = true
    var gtgPauseLeadH = 4
    var gtgResumeAfterH = 2
    var gtgFatigueHoldAllDay = true
    var gtgNotifyPauses = false
    /// Rest-and-run spec §5: on a date with a rest plan, no GTG prompts, snoozes or GTG day Live Activity (programs and
    /// logging stay available). Off by default: prompts continue.
    var gtgPauseOnRestDays = false
    var gtgSnoozeMin = 15
    var gtgHorizonH = 72
    var gtgDefaultWindow = Window()

    init() {}

    /// Reads raw `user_settings.notifications` bytes. Empty or `null` bytes, missing keys and out-of-range values
    /// read as their defaults.
    init(json: Data) {
        let root = (try? JSONDecoder().decode(JSONValue.self, from: json))?.objectValue ?? [:]
        self.init(object: root)
    }

    init(object root: [String: JSONValue]) {
        let d = NotificationPrefs.defaults
        func section(_ name: String) -> [String: JSONValue] { root[name]?.objectValue ?? [:] }
        func bool(_ o: [String: JSONValue], _ key: String, _ fallback: Bool) -> Bool {
            if case .bool(let b)? = o[key] { return b }
            return fallback
        }
        func int(_ o: [String: JSONValue], _ key: String, _ range: ClosedRange<Int>, _ fallback: Int) -> Int {
            guard let n = o[key]?.intValue, range.contains(n) else { return fallback }
            return n
        }
        func hhmm(_ o: [String: JSONValue], _ key: String, _ fallback: String) -> String {
            guard let s = o[key]?.stringValue, NotificationScheduler.minutes(fromHHMM: s) != nil else { return fallback }
            return s
        }

        enabled = bool(root, "enabled", d.enabled)

        let reminders = section("workout_reminders")
        workoutReminders = bool(reminders, "enabled", d.workoutReminders)
        defaultRemindBeforeMin = int(reminders, "default_remind_before_min", Range.defaultRemindBeforeMin, d.defaultRemindBeforeMin)
        reminderSnoozeMin = int(reminders, "snooze_min", Range.reminderSnoozeMin, d.reminderSnoozeMin)

        planReady = bool(section("plan_ready"), "enabled", d.planReady)

        maxTestReminders = bool(section("max_tests"), "weekend_reminder", d.maxTestReminders)

        let live = section("live_workout")
        liveActivity = bool(live, "live_activity", d.liveActivity)
        restAlert = live["rest_alert"]?.stringValue.flatMap(RestAlert.init(rawValue:)) ?? d.restAlert
        timeSensitive = bool(live, "time_sensitive", d.timeSensitive)
        restAlertLeadS = int(live, "rest_alert_lead_s", Range.restAlertLeadS, d.restAlertLeadS)
        restAdjustS = int(live, "rest_adjust_s", Range.restAdjustS, d.restAdjustS)
        finishedDismissMin = int(live, "finished_dismiss_min", Range.finishedDismissMin, d.finishedDismissMin)
        personalRecords = bool(live, "personal_records", d.personalRecords)

        let gtg = section("gtg")
        gtgEnabled = bool(gtg, "enabled", d.gtgEnabled)
        gtgLiveActivity = bool(gtg, "live_activity", d.gtgLiveActivity)
        gtgShowProgress = bool(gtg, "show_progress", d.gtgShowProgress)
        gtgPauseBeforeSessions = bool(gtg, "pause_before_sessions", d.gtgPauseBeforeSessions)
        gtgPauseLeadH = int(gtg, "pause_lead_h", Range.pauseLeadH, d.gtgPauseLeadH)
        gtgResumeAfterH = int(gtg, "resume_after_h", Range.resumeAfterH, d.gtgResumeAfterH)
        gtgFatigueHoldAllDay = bool(gtg, "fatigue_hold_all_day", d.gtgFatigueHoldAllDay)
        gtgNotifyPauses = bool(gtg, "notify_pauses", d.gtgNotifyPauses)
        gtgPauseOnRestDays = bool(gtg, "pause_on_rest_days", d.gtgPauseOnRestDays)
        gtgSnoozeMin = int(gtg, "snooze_min", Range.gtgSnoozeMin, d.gtgSnoozeMin)
        gtgHorizonH = int(gtg, "horizon_h", Range.horizonH, d.gtgHorizonH)
        let window = gtg["default_window"]?.objectValue ?? [:]
        var w = Window(start: hhmm(window, "start", d.gtgDefaultWindow.start),
                       end: hhmm(window, "end", d.gtgDefaultWindow.end),
                       intervalMin: int(window, "interval_min", Range.windowIntervalMin, d.gtgDefaultWindow.intervalMin))
        // Like the server: an inconsistent window falls back as a whole.
        if (NotificationScheduler.minutes(fromHHMM: w.end) ?? 0) <= (NotificationScheduler.minutes(fromHHMM: w.start) ?? 0) {
            w = d.gtgDefaultWindow
        }
        gtgDefaultWindow = w
    }

    static let defaults = NotificationPrefs()

    /// These prefs written into `raw` (the stored JSON): known keys are replaced, unknown keys at every level kept.
    func merged(into raw: Data) -> Data {
        var root = (try? JSONDecoder().decode(JSONValue.self, from: raw))?.objectValue ?? [:]
        func merge(_ name: String, _ values: [String: JSONValue]) {
            var section = root[name]?.objectValue ?? [:]
            for (k, v) in values { section[k] = v }
            root[name] = .object(section)
        }
        root["v"] = .number(1)
        root["enabled"] = .bool(enabled)
        merge("workout_reminders", [
            "enabled": .bool(workoutReminders),
            "default_remind_before_min": .from(defaultRemindBeforeMin),
            "snooze_min": .from(reminderSnoozeMin),
        ])
        merge("plan_ready", ["enabled": .bool(planReady)])
        merge("max_tests", ["weekend_reminder": .bool(maxTestReminders)])
        merge("live_workout", [
            "live_activity": .bool(liveActivity),
            "rest_alert": .string(restAlert.rawValue),
            "time_sensitive": .bool(timeSensitive),
            "rest_alert_lead_s": .from(restAlertLeadS),
            "rest_adjust_s": .from(restAdjustS),
            "finished_dismiss_min": .from(finishedDismissMin),
            "personal_records": .bool(personalRecords),
        ])
        var window = root["gtg"]?.objectValue?["default_window"]?.objectValue ?? [:]
        window["start"] = .string(gtgDefaultWindow.start)
        window["end"] = .string(gtgDefaultWindow.end)
        window["interval_min"] = .from(gtgDefaultWindow.intervalMin)
        merge("gtg", [
            "enabled": .bool(gtgEnabled),
            "live_activity": .bool(gtgLiveActivity),
            "show_progress": .bool(gtgShowProgress),
            "pause_before_sessions": .bool(gtgPauseBeforeSessions),
            "pause_lead_h": .from(gtgPauseLeadH),
            "resume_after_h": .from(gtgResumeAfterH),
            "fatigue_hold_all_day": .bool(gtgFatigueHoldAllDay),
            "notify_pauses": .bool(gtgNotifyPauses),
            "pause_on_rest_days": .bool(gtgPauseOnRestDays),
            "snooze_min": .from(gtgSnoozeMin),
            "horizon_h": .from(gtgHorizonH),
            "default_window": .object(window),
        ])
        return (try? JSONEncoder().encode(JSONValue.object(root))) ?? raw
    }

    // MARK: Derived gates

    /// GTG prompts may be scheduled on this device.
    var schedulesGTG: Bool { enabled && gtgEnabled }
    /// Workout reminders may be scheduled.
    var schedulesReminders: Bool { enabled && workoutReminders }
    /// "Plan ready" may be sent.
    var sendsPlanReady: Bool { enabled && planReady }
    /// The Saturday max-test reminder may be scheduled.
    var sendsMaxTestReminder: Bool { enabled && maxTestReminders }
    /// The rest-over alert (and a hold's alerts) may be scheduled.
    var schedulesRestAlert: Bool { enabled && restAlert != .off }
    /// A PR set from the lock screen may be announced with a notification (the in-app toast needs only
    /// `personalRecords`).
    var sendsPersonalRecords: Bool { enabled && personalRecords }
    /// The workout Live Activity may run.
    var showsWorkoutActivity: Bool { enabled && liveActivity }
    /// The GTG day Live Activity may run.
    var showsGTGActivity: Bool { enabled && gtgEnabled && gtgLiveActivity }
}

/// "Deliver on this iPhone" (spec §5.1): device-local, never synced.
enum NotificationDeviceSettings {
    static let deliverOnThisDeviceKey = "notifications.deliverOnThisDevice"

    static func deliversOnThisDevice(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: deliverOnThisDeviceKey) as? Bool ?? true
    }
}
