import ActivityKit
import Foundation

/// The grease-the-groove day Live Activity (notifications spec §9.6): today's sets per program, the next prompt and
/// any hold. Started only from the foreground, never remotely. Compiled into both the app and the widget extension.
struct GTGDayAttributes: ActivityAttributes {
    /// Local date, YYYY-MM-DD.
    var date: String
    var timezone: String

    struct Program: Codable, Hashable, Identifiable {
        var id: String                    // program id, wire string
        var name: String
        var repsPerSet: Int
        var setsToday: Int
        var repsToday: Int
        /// Today's prompts by the program's window (its implicit daily target), or nil.
        var targetSets: Int? = nil
    }

    struct ContentState: Codable, Hashable {
        /// Up to 3 programs.
        var programs: [Program]
        /// Today's next prompt only (`GTGStats.today`), never one on a later day.
        var nextPromptAt: Date?
        var heldUntil: Date?
        /// "Pull day at 17:30"
        var holdReason: String?
        /// Set when the day's windows are over or today's GTG is done: "Done for today · 9 sets · 45 reps", or
        /// "No more prompts today · 3 sets · 15 reps" short of the target.
        var finishedSummary: String?
        /// With `finishedSummary`: every target is in. False when the prompts ran out first; nil in a state from before
        /// this field (read as done).
        var targetMet: Bool? = nil
    }
}
