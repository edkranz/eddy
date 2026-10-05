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
                    Section {
                        if let s = states[id] {
                            MuscleRecoveryRows(state: s, timeZone: timeZone)
                        } else {
                            Text("No data yet").foregroundStyle(.secondary)
                        }
                    } header: {
                        if muscleIds.count > 1 { Text(names[id] ?? id) }
                    }
                }
                Section {
                    Text(RecoverySummary.asOfText(asOf, failed: false, timeZone: timeZone))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(muscleIds.count == 1 ? (names[muscleIds[0]] ?? "Muscle") : "Muscles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct MuscleRecoveryRows: View {
    let state: TrainingState.MuscleState
    let timeZone: TimeZone

    var body: some View {
        let pct = state.recoveryPct
        let tint = RecoveryColor.color(for: pct)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recovery")
                Spacer()
                Text("\(Int(pct.rounded()))%").font(.title3.weight(.semibold)).monospacedDigit()
                Text(RecoveryColor.label(for: pct))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(tint.opacity(0.18), in: Capsule())
                    .foregroundStyle(tint)
            }
            Capsule().fill(.quaternary)
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule().fill(tint).frame(width: geo.size.width * min(max(pct, 0), 100) / 100)
                    }
                }
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("muscleRecovery")

        HStack(alignment: .firstTextBaseline) {
            Text(RecoverySummary.readyInText(state.readyAt)).font(.body.weight(.medium))
            Spacer()
            if let readyAt = state.readyAt, readyAt > .now {
                Text(RecoverySummary.dayTimeText(readyAt, timeZone: timeZone))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("muscleReadyIn")

        WeeklyVolumeRow(state: state)
    }
}

/// "This week  7 / 10–20 sets" over a bar with the target range shaded and its ends labelled.
private struct WeeklyVolumeRow: View {
    let state: TrainingState.MuscleState

    var body: some View {
        let volume = WeeklyVolume(sets: state.weeklyHardSets, min: state.targetMin, max: state.targetMax)
        let tint: Color = switch volume.status {
        case .below: .orange
        case .inRange: .green
        case .above: .purple
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week")
                Spacer()
                Text(RecoverySummary.weeklySetsText(state)).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Rectangle().fill(Color.green.opacity(0.22))
                        .frame(width: max(w * (volume.bandEnd - volume.bandStart), 2))
                        .offset(x: w * volume.bandStart)
                    Capsule().fill(tint).frame(width: max(w * volume.fill, volume.sets > 0 ? 6 : 0))
                }
                .clipShape(Capsule())
                tick(NumberText.short(state.targetMin), at: w * volume.bandStart)
                tick(NumberText.short(state.targetMax), at: w * volume.bandEnd)
            }
            .frame(height: 8)
            .padding(.bottom, 16)
            Text(statusText(volume)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week")
        .accessibilityValue("\(NumberText.short(state.weeklyHardSets)) of \(NumberText.short(state.targetMin)) to "
            + "\(NumberText.short(state.targetMax)) hard sets. \(statusText(volume))")
        .accessibilityIdentifier("muscleWeeklyVolume")
    }

    private func tick(_ label: String, at x: CGFloat) -> some View {
        Text(label).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            .fixedSize()
            .position(x: x, y: 18)
    }

    private func statusText(_ v: WeeklyVolume) -> String {
        switch v.status {
        case .below: "\(NumberText.short(v.min - v.sets)) hard sets below the weekly target"
        case .inRange: "Within the weekly target"
        case .above: "\(NumberText.short(v.sets - v.max)) hard sets above the weekly target"
        }
    }
}
