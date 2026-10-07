import SwiftData
import SwiftUI

/// A run card's text, worked out once per plan, run and units (`RunPlanCard` keeps it in a `RenderMemo`): the title,
/// the targets, the description and notes, and once a Health run is matched, the run against the targets.
struct RunCardText: Equatable {
    var title: String
    var targets: String?
    var description: String?
    var notes: String?
    /// "Planned 8 km · 45 min → Ran 8.2 km · 42:10 · 5:08/km", only for a matched run.
    var comparison: String?

    struct Key: Equatable {
        let planId: UUID
        let updatedAt: Date
        let activityId: UUID?
        let activityUpdatedAt: Date?
        let units: UnitSystem
    }

    static func make(plan: PlannedWorkout, activity: ImportedActivity?, units: UnitSystem) -> RunCardText {
        let doc = plan.runDoc
        func text(_ s: String?) -> String? {
            let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return RunCardText(
            title: doc?.title ?? "Run",
            targets: doc.flatMap { RunFormat.targets($0, units: units) },
            description: text(doc?.description),
            notes: text(doc?.notes),
            comparison: activity.map { RunFormat.comparison(doc, run: $0.runActuals, units: units) })
    }

    /// A "Link to a run…" choice: "07:02 · 8.2 km · 42:10".
    static func choiceLabel(_ activity: ImportedActivity, units: UnitSystem, timeZone: TimeZone) -> String {
        var parts = [activity.startedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))]
        if let meters = activity.distanceM, meters > 0 {
            parts.append(RunFormat.distance(meters: meters, units: units, maxFractionDigits: 1))
        }
        parts.append(RunFormat.clock(activity.duration))
        return parts.joined(separator: " · ")
    }
}

/// What a run card's menu offers (rest-and-run spec §3.5).
struct RunCardMenu: Equatable {
    var canEditTime: Bool
    var canLink: Bool
    /// "Unlink" while the plan points at a run, "Mark not done" for one done by hand, nil otherwise.
    var unlinkTitle: String?

    var isEmpty: Bool { !canEditTime && !canLink && unlinkTitle == nil }

    init(plan: PlannedWorkout, activity: ImportedActivity?, candidates: [ImportedActivity], canEditTime: Bool) {
        let status = plan.statusValue
        self.canEditTime = canEditTime && status == .planned
        // Not while the plan points at a run, even one this iPhone doesn't have (deleted, or not pulled yet): the
        // menu offers Unlink alone then.
        canLink = status != .skipped && activity == nil && plan.activityId == nil && !candidates.isEmpty
        if activity != nil || plan.activityId != nil {
            unlinkTitle = "Unlink"
        } else if status == .done {
            unlinkTitle = "Mark not done"
        } else {
            unlinkTitle = nil
        }
    }
}

/// A rest day on Today (rest-and-run spec §5): "Rest", Claude's note and an outlined REST tag. No Start, Skip or
/// reminder; "GTG paused today" when GTG pauses on rest days.
struct RestPlanCard: View {
    let plan: PlannedWorkout
    let title: String
    let gtgPaused: Bool

    var body: some View {
        EddySection(title, content: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Rest").eddyText(.title).accessibilityIdentifier("restTitle")
                if let note = plan.restDoc?.trimmedNote {
                    Text(note).eddyText(.body).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                }
                if gtgPaused {
                    Text("GTG paused today")
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .accessibilityIdentifier("restGTGPaused")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("plan-\(plan.id.wireString)")
        }, trailing: {
            if plan.statusValue == .skipped {
                StatusBadge(status: .skipped)
            } else {
                EddyStatusTag(text: "Rest", tone: .outlined).accessibilityLabel("Rest day")
            }
        })
    }
}

/// A planned run on Today (rest-and-run spec §5). Planned: the type as the title, the start time and reminder, the
/// targets on one line, the description and notes, then Mark done and Skip (no Start); the menu has "Time and
/// reminder…" and, when the day has Health runs no other plan holds, "Link to a run…". Matched: a DONE tag and the run
/// against the targets, with Unlink in the menu.
struct RunPlanCard: View {
    let plan: PlannedWorkout
    let title: String
    /// The Health run this plan is matched to, if any.
    let activity: ImportedActivity?
    /// "Link to a run…" choices (`RunMatching.candidates`).
    let candidates: [ImportedActivity]
    let units: UnitSystem
    let timeZone: TimeZone
    let onMarkDone: () -> Void
    let onSkip: () -> Void
    /// nil hides Restore (the date has a rest day).
    let onRestore: (() -> Void)?
    let onLink: (ImportedActivity) -> Void
    let onUnlink: () -> Void
    var onEditTime: (() -> Void)?

    /// The card's text for the last plan, run and units seen: not worked out again on every Today redraw.
    @State private var memo = RenderMemo<RunCardText.Key, RunCardText>()

    var body: some View {
        let key = RunCardText.Key(planId: plan.id, updatedAt: plan.updatedAt, activityId: activity?.id,
                                  activityUpdatedAt: activity?.updatedAt, units: units)
        let text = memo.value(for: key) { RunCardText.make(plan: plan, activity: activity, units: units) }
        let status = plan.statusValue
        EddySection(title, content: {
            VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(text.title).eddyText(.title).multilineTextAlignment(.leading).accessibilityIdentifier("runTitle")
                        if let time = PlanSummaryRow.timeLine(plan) {
                            Text(time)
                                .eddyText(.caption)
                                .foregroundStyle(.ink2)
                                .accessibilityIdentifier("planTime")
                        }
                    }
                    Spacer(minLength: 8)
                    menu(status: status)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if let comparison = text.comparison {
                        Text(comparison)
                            .eddyText(.body)
                            .foregroundStyle(.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("runComparison")
                    } else if let targets = text.targets {
                        Text(targets)
                            .eddyText(.body, weight: .semibold)
                            .foregroundStyle(.ink)
                            .accessibilityIdentifier("runTargets")
                    }
                    if let description = text.description {
                        Text(description).eddyText(.body).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    if let notes = text.notes {
                        Text(notes).eddyText(.caption).foregroundStyle(.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(plan.warnings, id: \.self) { warning in
                    EddyWarning(warning.message, style: .caption)
                }
                actions(status: status)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("plan-\(plan.id.wireString)")
        }, trailing: {
            StatusBadge(status: status)
        })
    }

    @ViewBuilder
    private func actions(status: PlannedWorkoutStatus) -> some View {
        switch status {
        case .planned:
            EddyButtonPair {
                EddyButton("Mark done", action: onMarkDone).accessibilityIdentifier("runMarkDone")
            } secondary: {
                EddyButton("Skip", kind: .secondary, action: onSkip).accessibilityIdentifier("planSkip")
            }
            .padding(.top, 2)
        case .skipped:
            if let onRestore {
                EddyButton("Restore", kind: .secondary, action: onRestore)
            }
        case .started, .done:
            EmptyView()
        }
    }

    @ViewBuilder
    private func menu(status: PlannedWorkoutStatus) -> some View {
        let options = RunCardMenu(plan: plan, activity: activity, candidates: candidates, canEditTime: onEditTime != nil)
        if !options.isEmpty {
            Menu {
                if options.canEditTime, let onEditTime {
                    Button("Time and reminder…", systemImage: "clock", action: onEditTime)
                }
                if options.canLink {
                    Menu("Link to a run…", systemImage: "link") {
                        ForEach(candidates) { run in
                            Button(RunCardText.choiceLabel(run, units: units, timeZone: timeZone)) { onLink(run) }
                        }
                    }
                    .accessibilityIdentifier("runLink")
                }
                if let unlinkTitle = options.unlinkTitle {
                    Button(unlinkTitle, systemImage: "arrow.uturn.backward", action: onUnlink)
                        .accessibilityIdentifier("runUnlink")
                }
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
}

/// A run card's Health runs: the plan's matched run and the "Link to a run…" choices. The runs query lives here, not
/// on TodayView, so importing or syncing activities redraws run cards only, and a day without a run plan never
/// fetches activities.
struct RunPlanCardContainer<Card: View>: View {
    let plan: PlannedWorkout
    /// Today's plans: a run another plan holds isn't offered.
    let plans: [PlannedWorkout]
    let timeZone: TimeZone
    @ViewBuilder let card: (_ activity: ImportedActivity?, _ candidates: [ImportedActivity]) -> Card

    /// Health runs from the day before yesterday on.
    @Query(TodayQueries.runs) private var runs: [ImportedActivity]

    var body: some View {
        card(RunMatching.activity(for: plan, in: runs),
             RunMatching.candidates(for: plan, activities: runs, plans: plans, timeZone: timeZone))
    }
}

/// A run or rest day from "This week" (read only): the card's lines as a list.
struct PlanKindDetailView: View {
    let plan: PlannedWorkout
    var units: UnitSystem = .metric

    var body: some View {
        let isRest = plan.kindValue == .rest
        let text = isRest ? nil : RunCardText.make(plan: plan, activity: nil, units: units)
        let title = isRest ? "Rest" : text?.title ?? "Run"
        List {
            EddyListSection {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).eddyText(.title)
                        Spacer(minLength: 8)
                        if isRest {
                            EddyStatusTag(text: "Rest", tone: .outlined)
                        } else {
                            StatusBadge(status: plan.statusValue)
                        }
                    }
                    if let time = PlanSummaryRow.timeLine(plan) {
                        Text(time).eddyText(.caption).foregroundStyle(.ink2)
                    }
                    ForEach([plan.restDoc?.trimmedNote, text?.targets, text?.description, text?.notes].compactMap { $0 },
                            id: \.self) { line in
                        Text(line).eddyText(.body).foregroundStyle(.ink)
                    }
                }
                .padding(.vertical, EddyLayout.rowPad)
            }
            if let rationale = plan.rationale, !PlanRationale.paragraphs(rationale).isEmpty {
                EddyListSection("Why") {
                    PlanRationaleView(text: rationale)
                }
            }
        }
        .eddyList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "This week" and the History calendar mark runs and rest days with a glyph: ● a run, – a rest day.
enum PlanKindMarker {
    static func glyph(_ kind: PlanKind?) -> String? {
        switch kind {
        case .run: "●"
        case .rest: "–"
        case .strength, nil: nil
        }
    }

    /// The row title in "This week": the run's type ("Easy run") or "Rest"; a strength plan keeps its name.
    static func title(_ plan: PlannedWorkout) -> String {
        switch plan.kindValue {
        case .run: plan.runDoc?.title ?? "Run"
        case .rest: "Rest"
        case .strength, nil: plan.name
        }
    }
}
