import SwiftData
import SwiftUI

/// History › Runs & activities: workouts imported from Apple Health (M6).
struct ActivitiesListView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<ImportedActivity> { $0.deletedAt == nil }, sort: \ImportedActivity.startedAt, order: .reverse)
    private var activities: [ImportedActivity]
    @State private var showDuplicates = false

    var body: some View {
        let imperial = app.formatter.system == .imperial
        let listed = ImportedActivity.listed(activities, showDuplicates: showDuplicates)
        List {
            if activities.isEmpty {
                EddyEmptyState(title: "No activities yet", systemImage: "figure.run",
                               message: "Connect Apple Health in Settings.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if !listed.isEmpty {
                EddyListSection {
                    ForEach(listed) { activity in
                        NavigationLink {
                            ActivityDetailView(activity: activity)
                        } label: {
                            ActivityRow(activity: activity, imperial: imperial, timeZone: app.timeZone)
                        }
                    }
                }
            }
            // v1.1 §2: the server hides the same session recorded by two sources (or an Eddy workout's Health copy).
            if activities.contains(where: \.isDuplicate) {
                EddyListSection {
                    Toggle("Show duplicates", isOn: $showDuplicates)
                        .accessibilityIdentifier("showDuplicates")
                }
            }
        }
        .eddyList()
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
                .font(.eddy(.title))
                .foregroundStyle(.ink)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).font(.eddy(.headline))
                Text(activity.startedAt.formatted(Date.FormatStyle(timeZone: timeZone).weekday().day().month().hour().minute()))
                    .font(.eddy(.body))
                    .foregroundStyle(.ink2)
                if activity.isDuplicate {
                    Text("Duplicate").font(.eddy(.caption)).foregroundStyle(.ink2)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(p.distance ?? p.duration).font(.eddy(.body))
                if let intensity = activity.intensity {
                    ActivityIntensityChip(intensity: intensity)
                }
            }
        }
    }
}

/// Imported activity intensity (Grey Ledger §4): a chip with an 8 pt square in the recovery ramp's stop (Light green,
/// Moderate amber, Hard red) and the word in ink.
struct ActivityIntensityChip: View {
    let intensity: ActivityIntensity
    @Environment(\.eddyPalette) private var palette

    static func role(_ intensity: ActivityIntensity) -> EddyToken.Role {
        switch intensity {
        case .light: .recoveryHigh
        case .moderate: .recoveryMid
        case .hard: .recoveryLow
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            EddyRampSquare(color: palette.color(Self.role(intensity)))
            Text(intensity.label).eddyText(.micro).foregroundStyle(.ink)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .overlay { Rectangle().strokeBorder(palette.hairline, lineWidth: EddyStroke.frame) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Intensity \(intensity.label)")
    }
}
