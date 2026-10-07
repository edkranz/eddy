import SwiftUI

/// Selected muscle(s) from the body map: recovery, time to ready and this week's volume, each labelled.
struct MuscleDetailSheet: View {
    let muscleIds: [String]
    let names: [String: String]
    let states: [String: TrainingState.MuscleState]
    let asOf: Date?
    let timeZone: TimeZone
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(muscleIds, id: \.self) { id in
                    EddyListSection {
                        if let s = states[id] {
                            MuscleRecoveryRows(state: s, timeZone: timeZone)
                        } else {
                            Text("No data yet").foregroundStyle(.ink2)
                        }
                    } header: {
                        if muscleIds.count > 1 { EddyListHeader(names[id] ?? id) }
                    }
                }
                EddyListSection {
                    Text(RecoverySummary.asOfText(asOf, failed: false, timeZone: timeZone))
                        .eddyText(.caption).foregroundStyle(.ink2)
                }
            }
            .eddyList()
            .navigationTitle(muscleIds.count == 1 ? (names[muscleIds[0]] ?? "Muscle") : "Muscles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.eddyBarKey(.primary) }.eddyBarKeys() }
        }
    }
}

private struct MuscleRecoveryRows: View {
    let state: TrainingState.MuscleState
    let timeZone: TimeZone
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let pct = state.recoveryPct
        let tint = palette.recoveryColor(for: pct)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Recovery").eddyText(.body)
                Spacer()
                Text("\(Int(pct.rounded()))%").eddyText(.stat)
                HStack(spacing: 5) {
                    EddyRampSquare(color: tint)
                    Text(RecoveryColor.label(for: pct)).eddyText(.micro)
                }
            }
            EddyGauge(percent: pct, fill: tint, showsTarget: true)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("muscleRecovery")

        HStack(alignment: .firstTextBaseline) {
            Text(RecoverySummary.readyInText(state.readyAt)).eddyText(.body, weight: .semibold)
            Spacer()
            if let readyAt = state.readyAt, readyAt > .now {
                Text(RecoverySummary.dayTimeText(readyAt, timeZone: timeZone))
                    .eddyText(.caption).foregroundStyle(.ink2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("muscleReadyIn")

        WeeklyVolumeRow(state: state)
    }
}

/// "This week  7 / 10–20 sets" over an ink bar with the target range drawn as a `cell` band and its ends labelled.
private struct WeeklyVolumeRow: View {
    let state: TrainingState.MuscleState
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let volume = WeeklyVolume(sets: state.weeklyHardSets, min: state.targetMin, max: state.targetMax)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").eddyText(.body)
                Spacer()
                Text(RecoverySummary.weeklySetsText(state)).eddyText(.caption).foregroundStyle(.ink2)
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(palette.cell)
                    Rectangle().fill(palette.hairline)
                        .frame(width: max(w * (volume.bandEnd - volume.bandStart), 2))
                        .offset(x: w * volume.bandStart)
                    Rectangle().fill(palette.ink).frame(width: max(w * volume.fill, volume.sets > 0 ? 3 : 0))
                }
                .overlay(alignment: .leading) {
                    ForEach([volume.bandStart, volume.bandEnd], id: \.self) { edge in
                        Rectangle().fill(palette.ink).frame(width: 1, height: 15).offset(x: w * edge - 0.5)
                    }
                }
                tick(NumberText.short(state.targetMin), at: w * volume.bandStart)
                tick(NumberText.short(state.targetMax), at: w * volume.bandEnd)
            }
            .frame(height: 9)
            .padding(.bottom, 16)
            Text(statusText(volume)).eddyText(.caption).foregroundStyle(.ink2)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week")
        .accessibilityValue("\(NumberText.short(state.weeklyHardSets)) of \(NumberText.short(state.targetMin)) to "
            + "\(NumberText.short(state.targetMax)) hard sets. \(statusText(volume))")
        .accessibilityIdentifier("muscleWeeklyVolume")
    }

    private func tick(_ label: String, at x: CGFloat) -> some View {
        Text(label).eddyText(.micro).foregroundStyle(.ink2)
            .fixedSize()
            .position(x: x, y: 20)
    }

    private func statusText(_ v: WeeklyVolume) -> String {
        switch v.status {
        case .below: "\(NumberText.short(v.min - v.sets)) hard sets below the weekly target"
        case .inRange: "Within the weekly target"
        case .above: "\(NumberText.short(v.sets - v.max)) hard sets above the weekly target"
        }
    }
}
