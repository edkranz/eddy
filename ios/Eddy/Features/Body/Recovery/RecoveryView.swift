import SwiftData
import SwiftUI

struct MuscleSelection: Identifiable, Equatable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/// Body → Recovery (spec §10, Grey Ledger §9): the 4-up counts, the front and back map in the theme's recovery ramp,
/// the legend strip, and the recovery table sorted from least recovered. Tap a muscle for details.
struct RecoveryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.eddyPalette) private var palette
    @Query(sort: \Muscle.id) private var muscles: [Muscle]
    @State private var selection: MuscleSelection?

    var body: some View {
        let store = app.trainingState
        let states = store.musclesById
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let sorted = sortedStates(states)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                EddySummaryGrid(items: counts(sorted, asOf: store.state?.asOf), columns: 4)
                    .padding(.horizontal, EddyLayout.gutter)
                    .padding(.bottom, 12)

                DefaultBodyMap(muscles: muscles.map(MuscleMapping.init), recovery: store.recoveryById,
                               selected: selection?.ids ?? [], options: BodyMapOptions()) { ids in
                    selection = MuscleSelection(ids: ids)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, EddyLayout.gutter)
                .accessibilityIdentifier("bodyMap")

                legend
                    .padding(.horizontal, EddyLayout.gutter)
                    .padding(.vertical, 12)

                let asOf = RecoverySummary.asOfText(store.state?.asOf, failed: store.lastError != nil, timeZone: app.timeZone)
                Group {
                    if store.isStale() {
                        EddyWarning(asOf, style: .caption)
                    } else {
                        Text(asOf).eddyText(.caption).foregroundStyle(.ink2)
                    }
                }
                .padding(.horizontal, EddyLayout.gutter)
                .padding(.bottom, 8)

                EddySection("Muscles") {
                    VStack(spacing: 0) {
                        ForEach(Array(sorted.enumerated()), id: \.element.id) { index, s in
                            if index > 0 { EddyRule(.hairline) }
                            Button { selection = MuscleSelection(ids: [s.id]) } label: {
                                RecoveryTableRow(name: names[s.id] ?? s.id, state: s)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        // Paper here too: Today pushes this screen outside the Body tab's background.
        .eddyScreen()
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .sheet(item: $selection) { sel in
            MuscleDetailSheet(muscleIds: sel.ids, names: names, states: states, asOf: store.state?.asOf,
                              timeZone: app.timeZone)
                .presentationDetents([.medium, .large])
                .presentationBackground(.paper)
        }
    }

    /// Ready, Recovering and Fatigued with the ramp's stops (spec §3: high, mid, low) and the time of the data.
    private func counts(_ states: [TrainingState.MuscleState], asOf: Date?) -> [EddySummaryItem] {
        let ready = states.filter { $0.recoveryPct >= 90 }.count
        let recovering = states.filter { $0.recoveryPct >= 70 && $0.recoveryPct < 90 }.count
        let fatigued = states.filter { $0.recoveryPct < 70 }.count
        let time = asOf.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: app.timeZone)) }
        return [
            EddySummaryItem(key: "Ready", value: "\(ready)", square: palette.recoveryHigh, identifier: "countReady"),
            EddySummaryItem(key: "Recovering", value: "\(recovering)", square: palette.recoveryMid,
                            identifier: "countRecovering"),
            EddySummaryItem(key: "Fatigued", value: "\(fatigued)", square: palette.recoveryLow, identifier: "countFatigued"),
            EddySummaryItem(key: "As of", value: time ?? "–", identifier: "countAsOf"),
        ]
    }

    /// The ramp itself as a strip of 20 cells (every 5%) with its three bands named underneath.
    private var legend: some View {
        VStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(0..<EddyGauge.cells, id: \.self) { cell in
                    Rectangle().fill(palette.recoveryColor(for: Double(cell) * 5 + 2.5))
                }
            }
            .frame(height: 9)
            HStack {
                Text("Fatigued")
                Spacer()
                Text("Recovering")
                Spacer()
                Text("Ready")
            }
            .eddyText(.micro)
            .foregroundStyle(.ink2)
            Text("Tap a muscle · pinch to zoom · double-tap to reset")
                .eddyText(.caption)
                .foregroundStyle(.ink2)
                .padding(.top, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Colour key: fatigued, recovering, ready, from low to high recovery")
    }

    private func sortedStates(_ states: [String: TrainingState.MuscleState]) -> [TrainingState.MuscleState] {
        states.values.sorted { $0.recoveryPct < $1.recoveryPct || ($0.recoveryPct == $1.recoveryPct && $0.id < $1.id) }
    }
}

/// A recovery table row (Grey Ledger §7.7): the name in `headline`, the % in `data`, a ramp gauge with the 90% tick,
/// then "+34h" or "now".
struct RecoveryTableRow: View {
    let name: String
    let state: TrainingState.MuscleState
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let pct = state.recoveryPct
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).eddyText(.headline)
                Spacer(minLength: 8)
                Text("\(Int(pct.rounded()))%").eddyText(.data)
            }
            HStack(spacing: 10) {
                EddyGauge(percent: pct, fill: palette.recoveryColor(for: pct), showsTarget: true)
                Text(RecoverySummary.readyShortText(state.readyAt))
                    .eddyText(.caption)
                    .foregroundStyle(.ink2)
                    .frame(minWidth: 40, alignment: .trailing)
            }
            Text(RecoverySummary.weeklyText(state)).eddyText(.caption).foregroundStyle(.ink2)
        }
        .foregroundStyle(.ink)
        .padding(.vertical, EddyLayout.rowPad)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(pct.rounded())) percent, \(RecoveryColor.label(for: pct)), "
            + RecoverySummary.readyInText(state.readyAt))
    }
}
