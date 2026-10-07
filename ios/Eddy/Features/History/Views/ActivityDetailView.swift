import SwiftData
import SwiftUI

/// One imported activity with the light/moderate/hard override that replaces the engine's computed intensity (M6).
struct ActivityDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    let activity: ImportedActivity

    var body: some View {
        let p = ActivityPresentation(activity, imperial: app.settings?.units == UnitSystem.imperial.rawValue)
        Form {
            EddyListSection {
                LabeledContent("Started", value: activity.startedAt.formatted(
                    Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: app.timeZone)))
                LabeledContent("Duration", value: p.duration)
                if let distance = p.distance { LabeledContent("Distance", value: distance) }
                if let pace = p.pace { LabeledContent("Pace", value: pace) }
                if let heartRate = p.heartRate { LabeledContent("Heart rate", value: heartRate) }
                if let elevation = p.elevation { LabeledContent("Elevation", value: elevation) }
                if let level = activity.intensity {
                    LabeledContent("Intensity") { ActivityIntensityChip(intensity: level) }
                }
            }
            EddyListSection {
                Picker("Intensity", selection: intensity) {
                    Text("Auto").tag(ActivityIntensity?.none)
                    ForEach(ActivityIntensity.allCases) { level in
                        Text(level.label).tag(ActivityIntensity?.some(level))
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("activityIntensity")
            } header: {
                EddyListHeader("Intensity")
            } footer: {
                Text("Auto uses heart rate or pace. Pick a level to override it.")
            }
        }
        .eddyForm()
        .navigationTitle(p.title)
    }

    private var intensity: Binding<ActivityIntensity?> {
        Binding(
            get: { activity.intensity },
            set: { value in
                guard value != activity.intensity else { return }
                activity.setIntensityOverride(value)
                try? context.save()
                // Push now so the server's recovery map uses the new intensity.
                Task { await app.health.pushEdits() }
            }
        )
    }
}
