import SwiftData
import SwiftUI

/// History › Runs & activities: workouts imported from Apple Health (M6).
struct ActivitiesListView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<ImportedActivity> { $0.deletedAt == nil }, sort: \ImportedActivity.startedAt, order: .reverse)
    private var activities: [ImportedActivity]

    var body: some View {
        let imperial = app.settings?.units == UnitSystem.imperial.rawValue
        List {
            if activities.isEmpty {
                ContentUnavailableView(
                    "No activities yet",
                    systemImage: "figure.run",
                    description: Text("Runs, rides and walks from Apple Health show up here. Connect Health in Settings.")
                )
            }
            ForEach(activities) { activity in
                NavigationLink {
                    ActivityDetailView(activity: activity)
                } label: {
                    ActivityRow(activity: activity, imperial: imperial, timeZone: app.timeZone)
                }
            }
        }
        .navigationTitle("Runs & activities")
    }
}

struct ActivityRow: View {
    let activity: ImportedActivity
    let imperial: Bool
    let timeZone: TimeZone

    var body: some View {
        let p = ActivityPresentation(activity, imperial: imperial)
        HStack(spacing: 12) {
            Image(systemName: p.symbol)
                .font(.title3)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).font(.headline)
                Text(activity.startedAt.formatted(Date.FormatStyle(timeZone: timeZone).weekday().day().month().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(p.distance ?? p.duration).font(.subheadline.monospacedDigit())
                if activity.intensity != nil {
                    Text(p.intensity).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}
