import SwiftUI

struct StatusBadge: View {
    let status: PlannedWorkoutStatus

    var body: some View {
        let (text, color): (String, Color) = switch status {
        case .planned: ("Planned", .blue)
        case .started: ("In progress", .orange)
        case .done: ("Done", .green)
        case .skipped: ("Skipped", .secondary)
        }
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }
}

struct PlanCardView: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    let profileName: String?
    var formatter = UnitFormatter(system: .metric)
    /// Draws its own rounded background; off inside a List row, which already has one.
    var framed = true
    var onStart: (() -> Void)?
    var onSkip: (() -> Void)?
    var onRestore: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name).font(.title2.bold())
                    if let profileName {
                        Label(profileName, systemImage: "dumbbell").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                StatusBadge(status: plan.statusValue)
            }

            if let rationale = plan.rationale, !rationale.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Why this plan", systemImage: "sparkles").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(rationale).font(.callout)
                }
            }

            if !plan.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.warnings, id: \.self) { warning in
                        Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let summary = PlanDocSummary.decode(plan.docData) {
                ForEach(Array(summary.blocks.enumerated()), id: \.offset) { _, block in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(block.kind.rawValue.capitalized).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exerciseNames[item.exerciseId] ?? item.exerciseId).font(.headline)
                                ForEach(Array(item.setLines(formatter: formatter).enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                                }
                                if let notes = item.notes, !notes.isEmpty {
                                    Text(notes).font(.caption).foregroundStyle(.secondary).italic()
                                }
                            }
                        }
                    }
                }
            } else {
                Text("This plan's exercises couldn't be read.").foregroundStyle(.secondary)
            }

            switch plan.statusValue {
            case .planned:
                HStack {
                    if let onStart {
                        Button("Start", systemImage: "play.fill", action: onStart).buttonStyle(.borderedProminent)
                    }
                    if let onSkip {
                        Button("Skip", systemImage: "forward.end", action: onSkip).buttonStyle(.bordered)
                    }
                }
            case .skipped:
                if let onRestore {
                    Button("Restore plan", systemImage: "arrow.uturn.backward", action: onRestore).buttonStyle(.bordered)
                }
            case .started:
                Label("In progress. Finish the workout to mark this plan done.", systemImage: "figure.strengthtraining.traditional")
                    .font(.footnote).foregroundStyle(.secondary)
            case .done:
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .padding(framed ? 16 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(framed ? AnyShapeStyle(.background.secondary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 16))
        .accessibilityIdentifier("plan-\(plan.id.wireString)")
    }
}

/// One session with its variants and a picker by equipment profile.
struct PlanGroupCard: View {
    let group: PlanGroup
    let preferredProfileId: UUID?
    let exerciseNames: [String: String]
    let profileNames: [UUID: String]
    var formatter = UnitFormatter(system: .metric)
    var framed = true
    let onSelectProfile: (UUID?) -> Void
    let onStart: (PlannedWorkout) -> Void
    let onSkip: (PlannedWorkout) -> Void
    let onRestore: (PlannedWorkout) -> Void

    @State private var selectedId: UUID?

    private var selected: PlannedWorkout {
        if let selectedId, let match = group.variants.first(where: { $0.id == selectedId }) { return match }
        return TodayPlanner.defaultVariant(in: group, preferredProfileId: preferredProfileId)
    }

    private func label(_ plan: PlannedWorkout) -> String {
        plan.equipmentProfileId.flatMap { profileNames[$0] } ?? plan.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if group.variants.count > 1 {
                Picker("Where are you training?", selection: Binding(
                    get: { selected.id },
                    set: { id in
                        selectedId = id
                        onSelectProfile(group.variants.first { $0.id == id }?.equipmentProfileId)
                    }
                )) {
                    ForEach(group.variants) { variant in Text(label(variant)).tag(variant.id) }
                }
                .pickerStyle(.segmented)
            }
            let plan = selected
            PlanCardView(
                plan: plan,
                exerciseNames: exerciseNames,
                profileName: plan.equipmentProfileId.flatMap { profileNames[$0] },
                formatter: formatter,
                framed: framed,
                onStart: { onStart(plan) },
                onSkip: { onSkip(plan) },
                onRestore: { onRestore(plan) }
            )
        }
    }
}
