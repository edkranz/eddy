import SwiftData
import SwiftUI

struct SkillGoalRoute: Hashable {
    let goalId: UUID
    let skillId: String
}

/// Train → Skills: the active goals with progress toward the next step.
struct SkillsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<SkillGoal> { $0.active && $0.deletedAt == nil }, sort: \SkillGoal.startedAt)
    private var goals: [SkillGoal]
    @Query(sort: \Skill.name) private var skills: [Skill]
    @Query(sort: \SkillStep.sort) private var steps: [SkillStep]
    @State private var showingAddGoal = false

    var body: some View {
        List {
            if goals.isEmpty {
                VStack(spacing: 12) {
                    EddyEmptyState(title: "No skill goals", systemImage: "figure.gymnastics",
                                   message: "Pick a ladder, like planche or front splits.")
                    EddyButton("Add a skill goal", fullWidth: false) { showingAddGoal = true }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if !goals.isEmpty {
                EddyListSection {
                    ForEach(goals) { goal in
                        NavigationLink(value: SkillGoalRoute(goalId: goal.id, skillId: goal.skillId)) {
                            SkillGoalRow(
                                name: skills.first { $0.id == goal.skillId }?.name ?? goal.skillId,
                                stepName: steps.first { $0.id == goal.currentStepId }?.name,
                                // A cached response for an older step is never shown (a local advance changes the step).
                                progress: app.skillProgress.cached(goal.skillId).flatMap { $0.currentStepId == goal.currentStepId ? $0 : nil }
                            )
                        }
                        .accessibilityIdentifier("skill-goal-\(goal.skillId)")
                        .swipeActions {
                            Button("Delete", role: .destructive) { delete(goal) }.eddySwipeTint()
                        }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(goal) }.eddyMenuTint()
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationDestination(for: SkillGoalRoute.self) { route in
            SkillDetailView(route: route, store: app.skillProgress)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAddGoal = true } label: { Label("Add skill goal", systemImage: "plus") }
                    .eddyBarKey()
            }
            .eddyBarKeys()
        }
        .sheet(isPresented: $showingAddGoal) { AddSkillGoalSheet().presentationBackground(.paper) }
        .task(id: goals.map(\.skillId)) { await refreshAll() }
        .refreshable { await refreshAll() }
    }

    private func delete(_ goal: SkillGoal) {
        try? SkillGoalActions.delete(goal, context: context)
        app.requestSync()
    }

    private func refreshAll() async {
        let store = app.skillProgress
        let ids = goals.map(\.skillId)
        store.loadCached(ids)
        for id in ids { await store.refresh(id) }
    }
}

struct SkillGoalRow: View {
    let name: String
    let stepName: String?
    let progress: SkillProgressDTO?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.eddy(.headline))
                    Text(stepName ?? "Choose a starting step").font(.eddy(.caption)).foregroundStyle(.ink2)
                }
                Spacer()
                if progress?.readyToAdvance == true {
                    SkillChip(text: "Ready")
                } else if progress?.stalled == true {
                    SkillChip(text: "Stalled", outlined: true)
                }
            }
            ProgressRing(progress: Double(progress?.progressPct ?? 0) / 100)
        }
        .padding(.vertical, 4)
    }
}

/// A skill's state as a status tag: READY inverse, STALLED outlined.
struct SkillChip: View {
    let text: String
    var outlined = false

    var body: some View {
        EddyStatusTag(text: text, outlined: outlined)
    }
}
