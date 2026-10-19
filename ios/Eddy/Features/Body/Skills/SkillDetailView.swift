import Charts
import SwiftData
import SwiftUI

struct SkillDetailView: View {
    let route: SkillGoalRoute
    let store: SkillProgressStore

    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Environment(\.eddyPalette) private var palette
    @Query private var goals: [SkillGoal]
    @Query private var skills: [Skill]
    @Query private var steps: [SkillStep]
    @Query private var measurements: [SkillMeasurement]
    @Query private var allSteps: [SkillStep]
    @State private var pendingStep: SkillStep?
    @State private var showingLog = false
    @State private var confirmAdvance = false
    @State private var saveError: String?

    init(route: SkillGoalRoute, store: SkillProgressStore) {
        self.route = route
        self.store = store
        let goalId = route.goalId
        let skillId = route.skillId
        _goals = Query(filter: #Predicate<SkillGoal> { $0.id == goalId })
        _skills = Query(filter: #Predicate<Skill> { $0.id == skillId })
        _steps = Query(filter: #Predicate<SkillStep> { $0.skillId == skillId }, sort: \SkillStep.sort)
        _measurements = Query(filter: #Predicate<SkillMeasurement> { $0.skillId == skillId && $0.deletedAt == nil },
                              sort: \SkillMeasurement.at)
    }

    private var goal: SkillGoal? { goals.first }
    private var skill: Skill? { skills.first }
    private var nodes: [SkillStepNode] { steps.map(\.node) }
    private var currentStep: SkillStep? { steps.first { $0.id == goal?.currentStepId } }
    /// Server progress, only while it still describes the goal's current step.
    private var progress: SkillProgressDTO? {
        guard let p = store.cached(route.skillId), p.currentStepId == goal?.currentStepId else { return nil }
        return p
    }

    var body: some View {
        List {
            headerSection
            actionsSection
            trendSection
            ladderSection
        }
        .eddyList()
        .navigationTitle(skill?.name ?? "Skill")
        .diagnosticsScreen("Skill")
        .toolbar {
            EddyBarMenu {
                Button("Pause goal", systemImage: "pause.circle") { pause() }
            }
        }
        .eddySheet(isPresented: $showingLog) {
            if let skill {
                LogMeasurementSheet(skill: skill, steps: steps, currentStep: currentStep)
            }
        }
        .confirmationDialog(
            "Change current step?",
            isPresented: $pendingStep.isPresent,
            titleVisibility: .visible,
            presenting: pendingStep
        ) { step in
            Button("Make “\(step.name)” the current step") { setCurrent(step.id) }
        }
        .alert("Advance again so soon?", isPresented: $confirmAdvance) {
            Button("Advance anyway") { advance() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Advanced in the last 14 days. Hold each step about two weeks so tendons catch up.")
        }
        .eddyErrorAlert("Couldn’t save", message: $saveError)
        .task { await store.refresh(route.skillId) }
    }

    private var headerSection: some View {
        EddyListSection {
            VStack(alignment: .leading, spacing: 8) {
                ProgressRing(progress: Double(progress?.progressPct ?? 0) / 100)
                VStack(alignment: .leading, spacing: 4) {
                    Text(currentStep?.name ?? "Choose a starting step").font(.eddy(.headline))
                    if let criterion = currentStep?.criterion {
                        Text("Unlock: \(criterion.displayText)").font(.eddy(.body)).foregroundStyle(.ink2)
                    }
                    if let best = progress?.bestRecent {
                        Text("Best recent: \(best.summary)").font(.eddy(.caption))
                    }
                    HStack(spacing: 6) {
                        if progress?.readyToAdvance == true { EddyStatusTag(text: "Ready to advance") }
                        if progress?.stalled == true { EddyStatusTag(text: "Stalled 3+ weeks", outlined: true) }
                    }
                    if let asOf = progress.flatMap({ ISO8601.date(from: $0.asOf) }) {
                        Text("as of \(asOf.eddyDateTime(in: app.timeZone))")
                            .font(.eddy(.caption)).foregroundStyle(.ink2)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("skill-header")
        }
    }

    private var actionsSection: some View {
        EddyListSection {
            Button {
                requestAdvance()
            } label: {
                Label(currentStep?.criterion?.type == .selfAssessed ? "Mark achieved" : "Advance to next step",
                      systemImage: "arrow.up.circle")
            }
            .disabled(goal == nil || SkillTreeLogic.nextStepId(from: goal?.currentStepId, in: nodes) == nil)
            .accessibilityIdentifier("skill-advance")

            Button {
                regress()
            } label: {
                Label("Back to previous step", systemImage: "arrow.down.circle")
            }
            .disabled(SkillTreeLogic.previousStepId(from: goal?.currentStepId, in: nodes) == nil)

            if skill?.kind == "flexibility" {
                Button { showingLog = true } label: { Label("Log measurement", systemImage: "ruler") }
                    .accessibilityIdentifier("skill-log-measurement")
            }
        }
    }

    @ViewBuilder
    private var trendSection: some View {
        if skill?.kind == "flexibility" {
            let metric = currentStep?.criterion?.metric ?? measurements.last?.metric
            let points = measurements.filter { $0.metric == metric }
            EddyListSection("Trend") {
                if points.isEmpty {
                    Text("Log a measurement to start the trend.").foregroundStyle(.ink2)
                } else {
                    Chart(points) { m in
                        LineMark(x: .value("Date", m.at), y: .value("Value", m.value))
                            .foregroundStyle(palette.ink)
                        PointMark(x: .value("Date", m.at), y: .value("Value", m.value))
                            .foregroundStyle(palette.ink)
                    }
                    .chartYAxisLabel(SkillCriterion.unitLabel(points.last?.unit ?? ""))
                    .eddyChartAxes(palette)
                    .frame(height: 180)
                }
            }
        } else if let history = progress?.history, !history.isEmpty {
            EddyListSection("Trend") {
                Chart(history.indices, id: \.self) { i in
                    LineMark(x: .value("Session", i + 1), y: .value("Progress", history[i].pct))
                        .foregroundStyle(palette.ink)
                    // Met sessions are solid, the rest hollow.
                    PointMark(x: .value("Session", i + 1), y: .value("Progress", history[i].pct))
                        .foregroundStyle(palette.ink)
                        .symbol {
                            if history[i].met {
                                Rectangle().fill(palette.ink).frame(width: 7, height: 7)
                            } else {
                                Rectangle().strokeBorder(palette.ink, lineWidth: 1.5)
                                    .background { Rectangle().fill(palette.paper) }
                                    .frame(width: 8, height: 8)
                            }
                        }
                }
                .chartYScale(domain: 0...100)
                .eddyChartAxes(palette)
                .chartXAxisLabel("Session")
                .frame(height: 180)
            }
        }
    }

    private var ladderSection: some View {
        EddyListSection("Ladder") {
            ForEach(steps) { step in
                // Spec §13 K1: a step opens its exercise; "Make current step" is the row's swipe and context menu.
                Group {
                    if let exerciseId = step.exerciseId {
                        NavigationLink {
                            ExercisePageView(exerciseId: exerciseId)
                        } label: {
                            stepRow(step, showsChevron: true).eddyRowTapArea()
                        }
                    } else {
                        Button { pendingStep = step } label: { stepRow(step, showsChevron: false) }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading) {
                    Button("Make current", systemImage: "target") { pendingStep = step }
                        .eddySwipeTint()
                }
                .contextMenu {
                    Button("Make current step", systemImage: "target") { pendingStep = step }
                }
                .accessibilityIdentifier("skill-step-\(step.id)")
            }
        }
    }

    private func stepRow(_ step: SkillStep, showsChevron: Bool) -> SkillStepRow {
        SkillStepRow(
            step: step,
            status: SkillTreeLogic.status(of: step.id, current: goal?.currentStepId, in: nodes),
            branchFrom: SkillTreeLogic.branchParent(of: step.node, in: nodes)
                .flatMap { parent in steps.first { $0.id == parent }?.name },
            externalRequirements: step.requiresStepIds
                .filter { id in !steps.contains { $0.id == id } }
                .map { id in allSteps.first { $0.id == id }?.name ?? id },
            showsChevron: showsChevron
        )
    }

    private func requestAdvance() {
        guard let goal else { return }
        let recent = SkillTreeLogic.advances(in: goal.stepHistory, nodes: nodes, since: .now.addingTimeInterval(-14 * 86_400))
        if recent >= 1 { confirmAdvance = true } else { advance() }
    }

    private func advance() {
        guard let next = SkillTreeLogic.nextStepId(from: goal?.currentStepId, in: nodes) else { return }
        setCurrent(next)
    }

    private func regress() {
        guard let previous = SkillTreeLogic.previousStepId(from: goal?.currentStepId, in: nodes) else { return }
        setCurrent(previous)
    }

    private func setCurrent(_ stepId: String) {
        guard let goal else { return }
        SkillGoalActions.setCurrentStep(goal, to: stepId)
        persist()
    }

    private func pause() {
        guard let goal else { return }
        SkillGoalActions.pause(goal)
        persist()
    }

    private func persist() {
        do {
            try context.save()
        } catch {
            saveError = error.localizedDescription
            return
        }
        Task {
            // Push the step change first, so the server scores the new step.
            await app.refresh(afterLocalChange: true)
            await store.refresh(route.skillId)
        }
    }
}
