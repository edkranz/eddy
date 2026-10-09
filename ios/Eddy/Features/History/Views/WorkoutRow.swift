import SwiftUI

/// One line in a workout list: name, date, duration.
struct WorkoutRow: View {
    let workout: Workout
    /// The user's timezone (user_settings.timezone), so History and Today show the local start time.
    var timeZone: TimeZone = .current
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(workout.name).eddyText(.headline)
            // One Text, so a long line wraps between words instead of squeezing two side-by-side columns.
            Text(workout.startedAt.eddyWeekdayDateTime(in: timeZone)
                 + (workout.endedAt.map { " · " + TimeText.duration($0.timeIntervalSince(workout.startedAt)) } ?? ""))
            .eddyText(.caption)
            .foregroundStyle(.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}
