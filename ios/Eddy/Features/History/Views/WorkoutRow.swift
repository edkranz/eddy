import SwiftUI

/// One line in a workout list: name, date, duration, and an optional trailing view (Today's chevron).
struct WorkoutRow<Trailing: View>: View {
    let workout: Workout
    /// The user's timezone (user_settings.timezone), so History and Today show the local start time.
    var timeZone: TimeZone = .current
    @ViewBuilder var trailing: Trailing

    var body: some View {
        // One subtitle, so a long line wraps between words instead of squeezing two side-by-side columns.
        EddyRow(workout.name, subtitle:
            workout.startedAt.formatted(Date.FormatStyle(timeZone: timeZone).weekday().day().month().hour().minute())
                 + (workout.endedAt.map { " · " + UnitFormatter.duration($0.timeIntervalSince(workout.startedAt)) } ?? "")) {
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

extension WorkoutRow where Trailing == EmptyView {
    init(workout: Workout, timeZone: TimeZone = .current) {
        self.init(workout: workout, timeZone: timeZone) { EmptyView() }
    }
}
