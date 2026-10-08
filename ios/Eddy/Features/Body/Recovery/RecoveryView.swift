import SwiftData
import SwiftUI

struct MuscleSelection: Identifiable, Equatable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/// Body → Recovery (spec §10, Grey Ledger §9): the counts as three tiles, the front and back map in the theme's
/// recovery ramp on a card with its legend strip, and the recovery table card sorted from least recovered. Tap a
/// muscle for details (the map's accessibility hint says how; a stale warning shows only when the data is old).
/// The tiles filter: a tap shows only that band (the map colours and outlines just its muscles, the table lists
/// them), a second tap shows every muscle again. Today's Ready and Not ready tiles open it filtered.
struct RecoveryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.eddyPalette) private var palette
    @Query(sort: \Muscle.id) private var muscles: [Muscle]
    @State private var selection: MuscleSelection?
    /// The bands shown; empty shows every muscle.
    @State private var bands: Set<RecoveryBand>

    init(bands: Set<RecoveryBand> = []) {
        _bands = State(initialValue: bands)
    }

    var body: some View {
        let store = app.trainingState
        let states = store.musclesById
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let sorted = sortedStates(states)
        let shown = RecoverySummary.filter(sorted, bands: bands)
        // With a filter the map colours only the shown muscles (the rest go `muted`) and outlines them.
        let recovery = bands.isEmpty ? store.recoveryById
            : store.recoveryById.filter { id, _ in shown.contains { $0.id == id } }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                EddySummaryGrid(items: counts(sorted), columns: 3)
                    .padding(.horizontal, EddyLayout.cardMargin)
                    .padding(.bottom, EddyLayout.cardGap)

                EddySection {
                    DefaultBodyMap(muscles: muscles.map(MuscleMapping.init), recovery: recovery,
                                   selected: selection?.ids ?? (bands.isEmpty ? [] : shown.map(\.id)),
                                   options: BodyMapOptions()) { ids in
                        selection = MuscleSelection(ids: ids)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("bodyMap")
                    .accessibilityHint("Tap a muscle for details. Pinch to zoom, double-tap to reset.")

                    legend
                    if store.isStale() {
                        EddyWarning(RecoverySummary.asOfText(store.asOf, failed: store.lastError != nil,
                                                             timeZone: app.timeZone), style: .caption)
                    }
                }

                EddySection(RecoverySummary.listTitle(bands), content: {
                    VStack(spacing: 0) {
                        if shown.isEmpty && !sorted.isEmpty {
                            Text(RecoverySummary.emptyText(bands))
                                .eddyText(.body)
                                .foregroundStyle(.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, EddyLayout.rowPad)
                        }
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, s in
                            if index > 0 { EddyRule(.dotted) }
                            Button { selection = MuscleSelection(ids: [s.id]) } label: {
                                RecoveryTableRow(name: names[s.id] ?? s.id, state: s)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }, trailing: {
                    if !bands.isEmpty {
                        Button("Show all") { bands = [] }
                            .eddyText(.label)
                            .foregroundStyle(.ink)
                            .underline()
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("recoveryShowAll")
                    }
                })
            }
            .padding(.bottom, 24)
        }
        // Paper here too: Today pushes this screen outside the Body tab's background.
        .eddyScreen()
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
        .sheet(item: $selection) { sel in
            MuscleDetailSheet(muscleIds: sel.ids, names: names, states: states, asOf: store.asOf,
                              timeZone: app.timeZone)
                .presentationDetents([.medium, .large])
                .presentationBackground(.paper)
        }
    }

    /// Ready, Recovering and Fatigued with the ramp's stops (spec §3: high, mid, low), each a filter toggle.
    private func counts(_ states: [TrainingState.MuscleState]) -> [EddySummaryItem] {
        let squares: [RecoveryBand: Color] = [.ready: palette.recoveryHigh, .recovering: palette.recoveryMid,
                                              .fatigued: palette.recoveryLow]
        return RecoveryBand.allCases.map { band in
            EddySummaryItem(key: band.title, value: "\(RecoverySummary.filter(states, bands: [band]).count)",
                            square: squares[band], identifier: "count\(band.title)", isSelected: bands.contains(band)) {
                withAnimation(.easeOut(duration: 0.15)) { bands = RecoverySummary.toggle(bands, band) }
            }
        }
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
