import SwiftData
import SwiftUI

struct MuscleSelection: Identifiable, Equatable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/// Body → Recovery (spec §10): front/back heatmap, tap a muscle for details.
struct RecoveryView: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Muscle.id) private var muscles: [Muscle]
    @State private var side: BodyMapSide = .front
    @State private var selection: MuscleSelection?

    var body: some View {
        let store = app.trainingState
        let states = store.musclesById
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        ScrollView {
            VStack(spacing: 16) {
                Picker("Side", selection: $side) {
                    ForEach(BodyMapSide.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                DefaultBodyMap(side: side, female: app.settings?.sex == "female",
                               muscles: muscles.map { MuscleMapping(id: $0.id, musclemapIds: $0.musclemapIds) },
                               recovery: store.recoveryById) { ids in selection = MuscleSelection(ids: ids) }
                    .frame(maxWidth: .infinity)
                    .frame(height: 420)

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

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach([(0.0, "Fatigued"), (70.0, "Recovering"), (95.0, "Ready")], id: \.1) { pct, label in
                Label { Text(label) } icon: { Circle().fill(RecoveryColor.color(for: pct)).frame(width: 10, height: 10) }
                    .font(.caption)
            }
        }
    }

    private func sortedStates(_ states: [String: TrainingState.MuscleState]) -> [TrainingState.MuscleState] {
        states.values.sorted { $0.recoveryPct < $1.recoveryPct || ($0.recoveryPct == $1.recoveryPct && $0.id < $1.id) }
    }
}
