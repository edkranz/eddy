import SwiftData
import SwiftUI

/// Settings → Muscle recovery. Lists the 22 canonical muscles; tap to override τ, C and weekly targets.
struct MuscleOverridesView: View {
    @Query(sort: \Muscle.id) private var muscles: [Muscle]
    @Query(filter: #Predicate<MuscleOverride> { $0.deletedAt == nil }) private var overrides: [MuscleOverride]

    private static let regionOrder = ["upper", "arms", "core", "lower"]

    var body: some View {
        List {
            ForEach(Self.regionOrder, id: \.self) { region in
                Section(region.capitalized) {
                    ForEach(muscles.filter { $0.region == region }) { muscle in
                        NavigationLink {
                            MuscleOverrideEditor(muscle: muscle)
                        } label: {
                            HStack {
                                Text(muscle.name)
                                Spacer()
                                if overrides.contains(where: { $0.muscleId == muscle.id }) {
                                    Text("Custom").font(.caption).foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Text("Recovery time (τ) is multiplied by 0.85 when your training status is Trained and by 1.3 when Untrained. Eddy syncs your change and recalculates recovery on the server.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Muscle recovery")
    }
}

struct MuscleOverrideEditor: View {
    let muscle: Muscle
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<MuscleOverride> { $0.deletedAt == nil },
           sort: \MuscleOverride.updatedAt, order: .reverse) private var overrides: [MuscleOverride]
    @State private var draft = OverrideDraft()
    @State private var loaded = false

    /// Newest live override for this muscle; the server also lets the newest win (engine/load.ts).
    private var existing: MuscleOverride? { overrides.first { $0.muscleId == muscle.id } }

    var body: some View {
        let errors = draft.errors(referenceMin: muscle.weeklyTargetMin, referenceMax: muscle.weeklyTargetMax)
        Form {
            OptionalNumberRow(title: "Recovery time τ (h)", value: $draft.tauH, reference: muscle.tauH,
                              range: OverrideDraft.tauRange, step: 1)
            OptionalNumberRow(title: "Capacity C (sets)", value: $draft.capacityC, reference: muscle.capacityC,
                              range: OverrideDraft.capacityRange, step: 0.5)
            OptionalNumberRow(title: "Weekly min (sets)", value: $draft.weeklyMin, reference: muscle.weeklyTargetMin,
                              range: OverrideDraft.weeklyRange, step: 1)
            OptionalNumberRow(title: "Weekly max (sets)", value: $draft.weeklyMax, reference: muscle.weeklyTargetMax,
                              range: OverrideDraft.weeklyRange, step: 1)
            if !errors.isEmpty {
                Section { ForEach(errors, id: \.self) { Text($0).foregroundStyle(.red) } }
            }
            if existing != nil {
                Section { Button("Reset to defaults", role: .destructive) { reset() } }
            }
        }
        .navigationTitle(muscle.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(!errors.isEmpty)
            }
        }
        .onAppear {
            guard !loaded else { return }
            draft = OverrideDraft(existing)
            loaded = true
        }
    }

    private func save() {
        if draft.isEmpty {
            reset()
            return
        }
        let target: MuscleOverride
        if let existing {
            target = existing
        } else {
            target = MuscleOverride(muscleId: muscle.id)
            context.insert(target)
        }
        draft.apply(to: target)
        target.touch()
        try? context.save()
        app.requestSync()
        dismiss()
    }

    /// Tombstones every live override of this muscle (two devices may each have created one).
    private func reset() {
        let mine = overrides.filter { $0.muscleId == muscle.id }
        if !mine.isEmpty {
            let now = Date.now
            for o in mine { o.markDeleted(at: now) }
            try? context.save()
            app.requestSync()
        }
        dismiss()
    }
}

/// Toggle "Custom" on to edit; off means "use the reference value".
struct OptionalNumberRow: View {
    let title: String
    @Binding var value: Double?
    let reference: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        Section(title) {
            Toggle("Custom", isOn: Binding(
                get: { value != nil },
                set: { value = $0 ? (value ?? reference) : nil }))
            if let current = value {
                Stepper(value: Binding(get: { current }, set: { value = $0 }), in: range, step: step) {
                    Text(NumberText.short(current)).monospacedDigit()
                }
            } else {
                Text("Default: \(NumberText.short(reference))").foregroundStyle(.secondary)
            }
        }
    }
}
