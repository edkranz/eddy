import Foundation

/// Every notification identifier prefix and category Eddy uses (notifications spec §4), so prefix checks and the
/// sign-out sweep cover every category. Identifiers that already shipped keep their spelling.
enum NotificationIdentifiers {
    // MARK: Live workout
    /// The rest-over alert (M1). One at a time.
    static let restTimer = "eddy.rest-timer"
    /// A timed set's hold: "Switch sides" and "Hold done", `eddy.hold-timer.N`.
    static let holdTimer = "eddy.hold-timer."
    /// A PR set ticked from the lock screen: `eddy.pr.<set id>`. Unticking the set removes it.
    static let personalRecord = "eddy.pr."

    // MARK: Grease the groove
    /// Scheduled prompts: `gtg.<epoch>`.
    static let gtgPrompt = "gtg."
    /// "Couldn't log that" follow-ups: `gtgretry.<uuid>`.
    static let gtgRetry = "gtgretry."
    /// Debug test prompts: `gtgtest.<uuid>`.
    static let gtgTest = "gtgtest."
    /// The one pending snooze: `gtgsnooze.<epoch>`.
    static let gtgSnooze = "gtgsnooze."
    /// Opt-in "GTG held" notes: `gtghold.<plan id>`.
    static let gtgHold = "gtghold."

    // MARK: Plans
    /// Workout reminders: `plan.remind.<plan id or variant group>`; the reminder's snooze adds `.snooze`.
    static let planReminder = "plan.remind."
    static let planReminderSnoozeSuffix = ".snooze"
    /// "Plan ready": `plan.ready.<plan id>`.
    static let planReady = "plan.ready."

    // MARK: Max tests
    /// The Saturday 09:00 "max test due" reminder (#16 - Max test reminders). One at a time.
    static let maxTestWeekend = "eddy.maxtest.weekend"

    /// "Send a test notification" in Settings: `eddy.test.<uuid>`.
    static let test = "eddy.test."

    // MARK: Categories
    static let gtgCategory = "GTG_PROMPT"
    static let planReminderCategory = "PLAN_REMINDER"
    /// A reminder that fires the day before its plan: no Start.
    static let planReminderDayBeforeCategory = "PLAN_REMINDER.day_before"

    static let allPrefixes = [
        restTimer, holdTimer, personalRecord, gtgPrompt, gtgRetry, gtgTest, gtgSnooze, gtgHold, planReminder, planReady, maxTestWeekend, test,
    ]

    /// Any identifier Eddy schedules (sign-out removes all of them, pending and delivered).
    static func isEddy(_ identifier: String) -> Bool {
        allPrefixes.contains { identifier.hasPrefix($0) }
    }

    /// Any GTG notification: prompts, retries, test prompts, snoozes and hold notes.
    static func isGTG(_ identifier: String) -> Bool {
        [gtgPrompt, gtgRetry, gtgTest, gtgSnooze, gtgHold].contains { identifier.hasPrefix($0) }
    }

    /// GTG prompt categories: `GTG_PROMPT` (still registered for prompts scheduled by older builds), `GTG_PROMPT.r5`
    /// and `GTG_PROMPT.multi`.
    static func isGTGCategory(_ category: String) -> Bool {
        category.hasPrefix(gtgCategory)
    }

    /// Workout reminder categories: `PLAN_REMINDER` and `PLAN_REMINDER.day_before`.
    static func isPlanReminderCategory(_ category: String) -> Bool {
        category.hasPrefix(planReminderCategory)
    }
}
