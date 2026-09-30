import ActivityKit
import Foundation

/// Live Activity for the rest timer. Compiled into both the app and the EddyWidgets extension.
struct RestTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When the rest ends. The widget renders a system countdown to this date.
        var endsAt: Date
        /// e.g. "Bench Press · set 2 of 4"
        var detail: String
    }

    var workoutName: String
}
