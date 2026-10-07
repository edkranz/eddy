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

/// The plan's name, status, reason, warnings and Start / Skip, as one List row.
struct PlanSummaryRow: View {
    let plan: PlannedWorkout
    let profileName: String?
    var onStart: (() -> Void)?
    var onSkip: (() -> Void)?
    var onRestore: (() -> Void)?
    /// "Time and reminder…" (notifications §6.7), offered while the plan is planned.
    var onEditTime: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name).font(.title3.bold())
                    if let profileName {
                        Label(profileName, systemImage: "dumbbell").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let time = Self.timeLine(plan) {
                        Label(time, systemImage: plan.remindBeforeMin == nil ? "clock" : "bell")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("planTime")
                    }
                }
                Spacer()
                StatusBadge(status: plan.statusValue)
                if plan.statusValue == .planned, let onEditTime {
                    Menu {
                        Button("Time and reminder…", systemImage: "clock", action: onEditTime)
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                    .accessibilityLabel("Plan options")
                    .accessibilityIdentifier("planMenu")
                }
            }
            if let rationale = plan.rationale, !PlanRationale.paragraphs(rationale).isEmpty {
                PlanRationaleView(text: rationale)
            }
            ForEach(plan.warnings, id: \.self) { warning in
                Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            actions
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan-\(plan.id.wireString)")
    }

    /// "17:30 · reminder 30 min before", or nil for an untimed plan.
    static func timeLine(_ plan: PlannedWorkout) -> String? {
        guard let startTime = plan.startTime else { return nil }
        let time = PlanTime.display(startTime)
        guard let minutes = plan.remindBeforeMin else { return time }
        return "\(time) · reminder \(PlanTime.reminderLabel(minutes).lowercased())"
    }

    @ViewBuilder
    private var actions: some View {
        switch plan.statusValue {
        case .planned:
            HStack {
                if let onStart {
                    Button(action: onStart) { Text("Start").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
                if let onSkip {
                    Button(action: onSkip) { Text("Skip").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
            }
            .padding(.top, 2)
        case .skipped:
            if let onRestore {
                Button(action: onRestore) { Text("Restore").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        case .started:
            EmptyView()   // the badge says "In progress"; finishing the workout marks the plan done
        case .done:
            EmptyView()   // the badge says "Done"
        }
    }
}

/// The plan's exercises: one row each (List draws the dividers), a section per block when there are several.
struct PlanExerciseSections: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    var formatter = UnitFormatter(system: .metric)

    var body: some View {
        if let doc = PlanDocSummary.decode(plan.docData) {
            let blocks = doc.blocks.filter { !$0.items.isEmpty }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                Section(blocks.count > 1 ? block.kind.title : "Exercises") {
                    ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                        PlanExerciseRow(item: item, name: exerciseNames[item.exerciseId] ?? item.exerciseId, formatter: formatter)
                    }
                }
            }
        } else {
            Section { Text("This plan's exercises couldn't be read.").foregroundStyle(.secondary) }
        }
    }
}

/// An exercise in a plan or routine: thumbnail, name and set lines. Tapping opens the exercise page.
struct PlanExerciseRow: View {
    let item: TemplateItem
    let name: String
    let formatter: UnitFormatter
    var lines: [String]?
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app

    var body: some View {
        let exercise = try? Exercise.find(id: item.exerciseId, in: context)
        NavigationLink {
            ExercisePageView(exerciseId: item.exerciseId)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ExerciseCardHeader(name: exercise?.name ?? name, thumbnail: ExerciseThumbnail.url(for: exercise?.media ?? []))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array((lines ?? item.setLines(formatter: formatter, showRIR: app.tracksRIR)).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        Text(notes).font(.caption).foregroundStyle(.secondary).italic()
                    }
                }
                .padding(.leading, 56)
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("planExercise-\(item.exerciseId)")
    }
}

/// One session with its variants (a picker by equipment profile) as List sections.
struct PlanGroupSections: View {
    let group: PlanGroup
    let title: String
    let preferredProfileId: UUID?
    let exerciseNames: [String: String]
    let profileNames: [UUID: String]
    var formatter = UnitFormatter(system: .metric)
    let onSelectProfile: (UUID?) -> Void
    let onStart: (PlannedWorkout) -> Void
    let onSkip: (PlannedWorkout) -> Void
    let onRestore: (PlannedWorkout) -> Void
    var onEditTime: ((PlannedWorkout) -> Void)?

    @State private var selectedId: UUID?

    private var selected: PlannedWorkout {
        if let selectedId, let match = group.variants.first(where: { $0.id == selectedId }) { return match }
        return TodayPlanner.defaultVariant(in: group, preferredProfileId: preferredProfileId)
    }

    private func label(_ plan: PlannedWorkout) -> String {
        plan.equipmentProfileId.flatMap { profileNames[$0] } ?? plan.name
    }

    var body: some View {
        let plan = selected
        Section(title) {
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
            PlanSummaryRow(
                plan: plan,
                profileName: plan.equipmentProfileId.flatMap { profileNames[$0] },
                onStart: { onStart(plan) },
                onSkip: { onSkip(plan) },
                onRestore: { onRestore(plan) },
                onEditTime: onEditTime == nil ? nil : { onEditTime?(plan) }
            )
        }
        PlanExerciseSections(plan: plan, exerciseNames: exerciseNames, formatter: formatter)
    }
}

/// A plan from "This week", read only.
struct PlanDetailView: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    let profileName: String?
    var formatter = UnitFormatter(system: .metric)

    var body: some View {
        List {
            Section { PlanSummaryRow(plan: plan, profileName: profileName) }
            PlanExerciseSections(plan: plan, exerciseNames: exerciseNames, formatter: formatter)
        }
        .navigationTitle(plan.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
