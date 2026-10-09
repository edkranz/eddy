import SwiftUI

/// One line in a workout list: name, date and duration. Today's recent workouts put it in a link row
/// (`.buttonStyle(.eddyLink())`), which adds the chevron.
struct WorkoutRow: View {
    let workout: Workout
    /// The user's time zone (`user_settings.timezone`), so History and Today show the local start time.
    let timeZone: TimeZone

    var body: some View {
        // One subtitle, so a long line wraps between words instead of squeezing two side-by-side columns.
        EddyRow(workout.name, subtitle:
            workout.startedAt.eddyWeekdayDateTime(in: timeZone)
                 + (workout.endedAt.map { " · " + TimeText.duration($0.timeIntervalSince(workout.startedAt)) } ?? ""))
        .accessibilityElement(children: .combine)
    }
}
