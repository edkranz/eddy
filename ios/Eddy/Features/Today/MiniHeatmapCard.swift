import SwiftData
import SwiftUI

/// Today tab card (spec §10): small front + back heatmap and a one-line summary. Tapping opens Recovery.
struct MiniHeatmapCard: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Muscle.id) private var muscles: [Muscle]

    var body: some View {
        let store = app.trainingState
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        NavigationLink {
            RecoveryView().navigationTitle("Recovery")
        } label: {
            HStack(alignment: .center, spacing: 12) {
                DefaultBodyMap(muscles: muscles.map(MuscleMapping.init), recovery: store.recoveryById, selected: [],
                               options: BodyMapOptions(interactive: false, showsLabels: false), onSelect: { _ in })
                    .frame(height: 120)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recovery").font(.headline)
                    Text(RecoverySummary.headline(store.state?.muscles ?? []))
                    let tired = RecoverySummary.mostFatigued(store.state?.muscles ?? [], names: names)
                    if !tired.isEmpty {
                        Text("Recovering: \(tired.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(RecoverySummary.asOfText(store.state?.asOf, failed: store.lastError != nil,
                                                timeZone: app.timeZone))
                        .font(.caption2)
                        .foregroundStyle(store.state != nil && store.isStale() ? .orange : .secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier("miniHeatmapCard")
        .task { await store.refresh() }
    }
}
