import SwiftUI

/// A plan's status as a Grey Ledger tag: PLANNED and IN PROGRESS are inverse, DONE is green with a tick, SKIPPED is
/// outlined.
struct StatusBadge: View {
    let status: PlannedWorkoutStatus

    static func text(_ status: PlannedWorkoutStatus) -> String {
        switch status {
        case .planned: "Planned"
        case .started: "In progress"
        case .done: "Done"
        case .skipped: "Skipped"
        }
    }

    static func tone(_ status: PlannedWorkoutStatus) -> EddyStatusTag.Tone {
        switch status {
        case .planned, .started: .ink
        case .done: .done
        case .skipped: .outlined
        }
    }

    var body: some View {
        EddyStatusTag(text: Self.text(status), tone: Self.tone(status))
            .accessibilityLabel(Self.text(status))
    }
}

/// The plan's name, meta, reason, warnings and Start / Skip. Today's card leaves the reason out (it shows the
/// exercises instead) and links the name to the plan's page, where the reason is.
struct PlanSummaryRow: View {
    let plan: PlannedWorkout
    let profileName: String?
    var onStart: (() -> Void)?
    var onSkip: (() -> Void)?
    var onRestore: (() -> Void)?
    /// "Time and reminder…" (notifications §6.7), offered while the plan is planned.
    var onEditTime: (() -> Void)?
    /// Today shows the status in the section's label row instead.
    var showsStatus = true
    /// Claude's reason (the plan's page); Today's card leaves it out.
    var showsRationale = true
    /// The plan's page, opened from its name (Today).
    var detail: AnyView?
    /// Shown between the name and the actions (Today: the exercises).
    var exercises: AnyView?

    var body: some View {
        VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    if let detail {
                        NavigationLink {
                            detail
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(plan.name).eddyText(.title).multilineTextAlignment(.leading)
                                Text("›").eddyText(.body).foregroundStyle(.ink2).accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the plan and your agent's reasons")
                        .accessibilityIdentifier("planDetail")
                    } else {
                        Text(plan.name).eddyText(.title)
                    }
                    if let profileName {
                        Text(profileName).eddyText(.caption).foregroundStyle(.ink2)
                    }
                    if let time = Self.timeLine(plan) {
                        Text(time)
                            .eddyText(.caption)
                            .foregroundStyle(.ink2)
                            .accessibilityIdentifier("planTime")
                    }
                }
                Spacer(minLength: 8)
                if showsStatus { StatusBadge(status: plan.statusValue) }
                if plan.statusValue == .planned, let onEditTime {
                    Menu {
                        Button("Time and reminder…", systemImage: "clock", action: onEditTime)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.eddy(.headline))
                            .foregroundStyle(.ink)
                            .frame(width: EddyLayout.minTap, height: EddyLayout.minTap)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Plan options")
                    .accessibilityIdentifier("planMenu")
                }
            }
            if showsRationale, let rationale = plan.rationale, !PlanRationale.paragraphs(rationale).isEmpty {
                PlanRationaleView(text: rationale)
            }
            if let exercises { exercises }
            ForEach(plan.warnings, id: \.self) { warning in
                EddyWarning(warning.message, style: .caption)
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
            if let onStart, let onSkip {
                EddyButtonPair {
                    EddyButton("Start", action: onStart).accessibilityIdentifier("planStart")
                } secondary: {
                    EddyButton("Skip", kind: .secondary, action: onSkip).accessibilityIdentifier("planSkip")
                }
                .padding(.top, 2)
            } else if let onStart {
                EddyButton("Start", action: onStart).accessibilityIdentifier("planStart")
            }
        case .skipped:
            if let onRestore {
                EddyButton("Restore", kind: .secondary, action: onRestore)
            }
        case .started:
            EmptyView()   // the tag says "In progress"; finishing the workout marks the plan done
        case .done:
            DonePlanPRLine(planId: plan.id)   // the tag says "Done"; the workout's best PR, if it set one
        }
    }
}

/// The plan's exercises as List sections (a plan from "This week"): one row each, a section per block.
struct PlanExerciseSections: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    var formatter = UnitFormatter(system: .metric)

    @Environment(\.modelContext) private var context

    var body: some View {
        if let doc = plan.templateDoc {   // memoised per docData
            let blocks = doc.blocks.filter { !$0.items.isEmpty }
            let cards = Exercise.cards(for: doc.allItems.map(\.exerciseId), in: context)   // one fetch, not one per row
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                EddyListSection(blocks.count > 1 ? block.kind.title : "Exercises") {
                    ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                        PlanExerciseRow(item: item, name: exerciseNames[item.exerciseId] ?? item.exerciseId,
                                        formatter: formatter, index: index + 1,
                                        thumbnail: cards[item.exerciseId]?.thumbnail, showsChevron: false)
                    }
                }
            }
        } else {
            EddyListSection {
                Text("This plan's exercises couldn't be read.").foregroundStyle(.ink2)
            }
        }
    }
}

/// The plan's exercises inside Today's plan card: rows divided by dotted rules, a `micro` title per block when there
/// is more than one (Grey Ledger §7.7).
struct PlanExerciseList: View {
    let plan: PlannedWorkout
    let exerciseNames: [String: String]
    var formatter = UnitFormatter(system: .metric)

    var body: some View {
        if let doc = plan.templateDoc {   // memoised per docData (was decoded on every Today redraw)
            let blocks = doc.blocks.filter { !$0.items.isEmpty }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    if blocks.count > 1 {
                        Text(block.kind.title).eddyText(.micro).foregroundStyle(.ink2).padding(.top, 8)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                        EddyRule(.dotted)
                        PlanExerciseRow(item: item, name: exerciseNames[item.exerciseId] ?? item.exerciseId,
                                        formatter: formatter, index: index + 1, showsThumbnail: false)
                    }
                }
                EddyRule(.dotted)
            }
        } else {
            Text("This plan's exercises couldn't be read.").eddyText(.caption).foregroundStyle(.ink2)
        }
    }
}

/// An exercise in a plan or routine: an index column, the name and its set lines ("3 × 6–8 · 62.5 kg · RIR 2").
/// Tapping opens the exercise page. Thumbnails, where shown, are grayscale.
struct PlanExerciseRow: View {
    let item: TemplateItem
    let name: String
    let formatter: UnitFormatter
    var lines: [String]?
    var index: Int?
    var showsThumbnail = true
    /// The thumbnail's URL, looked up by the list (`Exercise.cards`, one fetch for every row).
    var thumbnail: URL?
    /// Off in a List, which draws its own disclosure chevron.
    var showsChevron = true
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationLink {
            ExercisePageView(exerciseId: item.exerciseId)
        } label: {
            HStack(alignment: .top, spacing: 0) {
                if let index {
                    Text("\(index)")
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .frame(width: 18, alignment: .leading)
                        .padding(.top, 2)
                }
                if showsThumbnail {
                    ExerciseThumbnailView(url: thumbnail, size: 32)
                        .padding(.trailing, 10)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .eddyText(.body, weight: .semibold)
                        .foregroundStyle(.ink)
                        .multilineTextAlignment(.leading)
                    ForEach(Array((lines ?? item.setLines(formatter: formatter, showRIR: app.tracksRIR)).enumerated()),
                            id: \.offset) { _, line in
                        Text(line).eddyText(.caption).foregroundStyle(.ink2)
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        // No italic: JetBrains Mono ships upright faces only (spec §5); the note is caption ink2.
                        Text(notes).eddyText(.caption).foregroundStyle(.ink2)
                    }
                }
                Spacer(minLength: 8)
                if showsChevron {
                    Text("›").eddyText(.body).foregroundStyle(.ink2).accessibilityHidden(true)
                }
            }
            .padding(.vertical, EddyLayout.rowPad)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("planExercise-\(item.exerciseId)")
    }
}

/// One session on Today, one card: its variants as chips (by equipment profile), the plan's name (opening its page),
/// its exercises, warnings and Start / Skip.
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
    /// nil hides Restore (the date has a rest day).
    let onRestore: ((PlannedWorkout) -> Void)?
    var onEditTime: ((PlannedWorkout) -> Void)?

    @State private var selectedId: UUID?

    private var selected: PlannedWorkout {
        if let selectedId, let match = group.variants.first(where: { $0.id == selectedId }) { return match }
        return TodayPlanner.defaultVariant(in: group, preferredProfileId: preferredProfileId)
    }

    private func label(_ plan: PlannedWorkout) -> String {
        plan.equipmentProfileId.flatMap { profileNames[$0] } ?? plan.name
    }

    private var selection: Binding<UUID> {
        Binding(
            get: { selected.id },
            set: { id in
                selectedId = id
                onSelectProfile(group.variants.first { $0.id == id }?.equipmentProfileId)
            }
        )
    }

    var body: some View {
        let plan = selected
        EddySection(title, content: {
            if group.variants.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    EddyChips(options: group.variants.map(\.id), selection: selection) { id in
                        group.variants.first { $0.id == id }.map { label($0) } ?? ""
                    }
                }
                // A labelled container: without .contain the label would replace each chip's own.
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Where are you training?")
            }
            let profileName = plan.equipmentProfileId.flatMap { profileNames[$0] }
            PlanSummaryRow(
                plan: plan,
                profileName: profileName,
                onStart: { onStart(plan) },
                onSkip: { onSkip(plan) },
                onRestore: onRestore.map { restore in { restore(plan) } },
                onEditTime: onEditTime == nil ? nil : { onEditTime?(plan) },
                showsStatus: false,
                showsRationale: false,
                detail: AnyView(PlanDetailView(plan: plan, exerciseNames: exerciseNames, profileName: profileName,
                                               formatter: formatter)),
                exercises: AnyView(PlanExerciseList(plan: plan, exerciseNames: exerciseNames, formatter: formatter))
            )
        }, trailing: {
            StatusBadge(status: plan.statusValue)
        })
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
            EddyListSection {
                PlanSummaryRow(plan: plan, profileName: profileName).padding(.vertical, EddyLayout.rowPad)
            }
            PlanExerciseSections(plan: plan, exerciseNames: exerciseNames, formatter: formatter)
        }
        .eddyList()
        .navigationTitle(plan.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
