import SwiftData
import SwiftUI

/// History › Runs & activities: workouts imported from Apple Health (M6).
struct ActivitiesListView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<ImportedActivity> { $0.deletedAt == nil }, sort: \ImportedActivity.startedAt, order: .reverse)
    private var activities: [ImportedActivity]
    @State private var showDuplicates = false

    var body: some View {
        let imperial = app.settings?.units == UnitSystem.imperial.rawValue
        let listed = ImportedActivity.listed(activities, showDuplicates: showDuplicates)
        List {
            if activities.isEmpty {
                ContentUnavailableView(
                    "No activities yet",
                    systemImage: "figure.run",
                    description: Text("Connect Apple Health in Settings.")
                )
            }
            ForEach(listed) { activity in
                NavigationLink {
                    ActivityDetailView(activity: activity)
                } label: {
                    ActivityRow(activity: activity, imperial: imperial, timeZone: app.timeZone)
                }
            }
            // v1.1 §2: the server hides the same session recorded by two sources (or an Eddy workout's Health copy).
            if activities.contains(where: \.isDuplicate) {
                Section {
                    Toggle("Show duplicates", isOn: $showDuplicates)
                        .accessibilityIdentifier("showDuplicates")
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
                if activity.isDuplicate {
                    Text("Duplicate").font(.caption).foregroundStyle(.secondary)
                }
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
