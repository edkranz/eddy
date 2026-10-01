import SwiftUI

/// One line in a workout list: name, date, duration.
struct WorkoutRow: View {
    let workout: Workout
    /// The user's timezone (user_settings.timezone), so History and Today show the local start time.
    var timeZone: TimeZone = .current
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.name).font(.headline)
            HStack {
                Text(workout.startedAt, format: Date.FormatStyle(timeZone: timeZone).weekday().day().month().hour().minute())
                if let end = workout.endedAt {
                    Text("· \(UnitFormatter.duration(end.timeIntervalSince(workout.startedAt)))")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
