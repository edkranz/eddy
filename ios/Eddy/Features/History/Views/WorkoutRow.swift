import SwiftUI

/// One line in a workout list: name, date, duration.
struct WorkoutRow: View {
    let workout: Workout
    /// The user's timezone (user_settings.timezone), so History and Today show the local start time.
    var timeZone: TimeZone = .current
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.name).font(.headline)
            // One Text, so a long line wraps between words instead of squeezing two side-by-side columns.
            Text(workout.startedAt.formatted(Date.FormatStyle(timeZone: timeZone).weekday().day().month().hour().minute())
                 + (workout.endedAt.map { " · " + UnitFormatter.duration($0.timeIntervalSince(workout.startedAt)) } ?? ""))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
