import SwiftData
import SwiftUI

struct MuscleSelection: Identifiable, Equatable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/// Body → Recovery (spec §10): front and back heatmap side by side, tap a muscle for details.
struct RecoveryView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Muscle.id) private var muscles: [Muscle]
    @State private var selection: MuscleSelection?

    var body: some View {
        let store = app.trainingState
        let states = store.musclesById
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        ScrollView {
            VStack(spacing: 16) {
                DefaultBodyMap(muscles: muscles.map(MuscleMapping.init), recovery: store.recoveryById,
                               selected: selection?.ids ?? [], options: BodyMapOptions()) { ids in
                    selection = MuscleSelection(ids: ids)
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("bodyMap")

                legend

                Text(RecoverySummary.asOfText(store.state?.asOf, failed: store.lastError != nil, timeZone: app.timeZone))
                    .font(.footnote)
                    .foregroundStyle(store.isStale() ? .orange : .secondary)

                VStack(spacing: 0) {
                    ForEach(sortedStates(states)) { s in
                        Button { selection = MuscleSelection(ids: [s.id]) } label: {
                            HStack {
                                Circle().fill(RecoveryColor.color(for: s.recoveryPct)).frame(width: 10, height: 10)
                                Text(names[s.id] ?? s.id)
                                Spacer()
                                Text("\(Int(s.recoveryPct.rounded()))%").monospacedDigit()
                                Text(RecoverySummary.weeklyText(s)).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .padding()
        }
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .sheet(item: $selection) { sel in
            MuscleDetailSheet(muscleIds: sel.ids, names: names, states: states, asOf: store.state?.asOf,
                              timeZone: app.timeZone)
                .presentationDetents([.medium, .large])
        }
    }

    /// The colour ramp itself (OKLab stops every 5%) with its three bands named underneath.
    private var legend: some View {
        VStack(spacing: 4) {
            Capsule()
                .fill(LinearGradient(colors: stride(from: 0.0, through: 100, by: 5).map(RecoveryColor.color(for:)),
                                     startPoint: .leading, endPoint: .trailing))
                .frame(height: 6)
            HStack {
                Text("Fatigued")
                Spacer()
                Text("Recovering")
                Spacer()
                Text("Ready")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            Text("Tap a muscle · pinch to zoom · double-tap to reset")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
        .padding(.horizontal, 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Colour key: red is fatigued, amber recovering, green ready")
    }

    private func sortedStates(_ states: [String: TrainingState.MuscleState]) -> [TrainingState.MuscleState] {
        states.values.sorted { $0.recoveryPct < $1.recoveryPct || ($0.recoveryPct == $1.recoveryPct && $0.id < $1.id) }
    }
}
