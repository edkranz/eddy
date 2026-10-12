import ActivityKit
import Foundation

/// The live workout Live Activity (notifications spec §8.1): runs for the whole workout and shows the next set, the
/// rest countdown, a timed set's hold and the Done set / Skip / Pause buttons. Replaces `RestTimerAttributes`. Compiled into both the app
/// and the EddyWidgets extension; updates are local only (`pushType: nil`).
struct WorkoutActivityAttributes: ActivityAttributes {
    /// The workout's id as a wire string, so intents can refuse a stale activity.
    var workoutId: String
    var workoutName: String
    var startedAt: Date

    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable {
            case ready, resting, restPaused, finished
            /// A timed set's hold is running, switching to its other side, or counting down to its first.
            case holding, switchingSides, gettingReady
        }

        var phase: Phase
        var exerciseName: String          // "Bench Press"
        var setLabel: String              // "Set 3/4" / "Set 2/3 · Left" / "Warm-up 1/2"
        var target: String?               // "80 kg × 6–8 @ RIR 2" / "Hold 30s" / "8–12 reps"
        var previous: String?             // "Last: 80 kg × 8"
        var nextUp: String?               // "Next: Barbell Row · 60 kg × 8"
        /// The set Done would complete; nil when every set is ticked.
        var nextSetId: String?
        var restEndsAt: Date?             // .resting
        var restRemainingS: Int?          // .restPaused
        var restTotalS: Int?
        var completedSets: Int
        var totalSets: Int
        /// The +/− rest step (`notifications.live_workout.rest_adjust_s`).
        var restAdjustS: Int
        /// The finished summary ("52 min · 18 sets · 6,420 kg"); .finished only.
        var summary: String?
        /// The next set is the first of its exercise to be done, so the lock screen says "Next exercise".
        var startsExercise: Bool? = nil
        /// .holding / .switchingSides / .gettingReady: the set the hold is on (`exerciseName`, `setLabel` and `target`
        /// describe it), when its side started, and when the side, the switch or the countdown ends (nil while a hold
        /// without a target counts up).
        var holdSetId: String? = nil
        var holdStartedAt: Date? = nil
        var holdEndsAt: Date? = nil
        /// .switchingSides / .gettingReady: when the next side ends (nil: it counts up), so the widget counts it down
        /// unaided.
        var holdNextEndsAt: Date? = nil
    }
}

/// The rest-only Live Activity of earlier builds. Kept so a leftover activity can be found and ended once
/// (`WorkoutActivityController.reconcile`); nothing starts one any more.
struct RestTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var endsAt: Date
        var detail: String
    }

    var workoutName: String
}
