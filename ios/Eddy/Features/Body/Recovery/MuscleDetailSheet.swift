import SwiftUI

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
                    Section(names[id] ?? id) {
                        if let s = states[id] {
                            LabeledContent("Recovery") {
                                Text("\(Int(s.recoveryPct.rounded()))% · \(RecoveryColor.label(for: s.recoveryPct))")
                                    .foregroundStyle(RecoveryColor.color(for: s.recoveryPct))
                            }
                            LabeledContent("Ready", value: RecoverySummary.readyText(s.readyAt, timeZone: timeZone))
                            LabeledContent("This week", value: RecoverySummary.weeklyText(s))
                            ProgressView(value: min(s.weeklyHardSets, s.targetMax), total: max(s.targetMax, 1))
                                .tint(s.weeklyHardSets < s.targetMin ? .orange : .green)
                        } else {
                            Text("No data yet").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Text(RecoverySummary.asOfText(asOf, failed: false, timeZone: timeZone))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(muscleIds.count == 1 ? (names[muscleIds[0]] ?? "Muscle") : "Muscles")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
