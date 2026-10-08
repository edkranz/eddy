import Foundation

/// Splits iOS's 64-pending-request cap across Eddy's categories (notifications spec §7.4). Pure.
///
/// Priority: what is already pending outside this reschedule (rest over, a hold's alerts, snoozes, retries) is counted
/// first, then workout reminders, then GTG hold notes, and GTG prompts get the rest. The total stays at 60 or fewer.
struct NotificationBudget: Equatable, Sendable {
    var reminders: Int
    var holdNotes: Int
    var gtgPrompts: Int

    /// Total pending requests Eddy allows itself, leaving 4 of iOS's 64 spare.
    static let maxPendingTotal = 60
    static let maxReminders = 6
    static let maxHoldNotes = 3
    /// iOS keeps only the 64 soonest pending requests; GTG never takes more than this.
    static let maxGTGPrompts = 56

    static func allocate(pendingOutsideScheduler: Int, wantedReminders: Int = maxReminders,
                         wantedHoldNotes: Int = maxHoldNotes) -> NotificationBudget {
        var left = max(0, maxPendingTotal - pendingOutsideScheduler)
        let reminders = min(maxReminders, max(0, wantedReminders), left)
        left -= reminders
        let holds = min(maxHoldNotes, max(0, wantedHoldNotes), left)
        left -= holds
        return NotificationBudget(reminders: reminders, holdNotes: holds, gtgPrompts: min(maxGTGPrompts, left))
    }
}
