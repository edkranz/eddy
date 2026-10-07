import SwiftData
import SwiftUI

/// Today: recovery card, Claude's planned workout(s) for today with Start / Skip, the week ahead, and recent workouts.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(TodayQueries.recent) private var recent: [Workout]
    @Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil }, sort: \PlannedWorkout.date) private var plans: [PlannedWorkout]
    @Query(filter: #Predicate<Workout> { $0.deletedAt == nil && $0.plannedWorkoutId != nil }) private var linkedWorkouts: [Workout]
    @Query(filter: #Predicate<EquipmentProfile> { $0.deletedAt == nil }, sort: \EquipmentProfile.sort) private var profiles: [EquipmentProfile]
    @State private var errorMessage: String?
    @State private var guidedSession: GuidedSession?
    @State private var timeTarget: PlannedWorkout?
    @AppStorage("eddy.mobility.dismissedOn") private var mobilityDismissedOn = ""
    @Query private var muscles: [Muscle]
    @Query(filter: #Predicate<GTGProgram> { $0.active == true && $0.deletedAt == nil }) private var gtgPrograms: [GTGProgram]

    private var today: String { TodayPlanner.localDateString(.now, timeZone: app.timeZone) }
    private var profileNames: [UUID: String] { Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    private var actions: TodayActions { TodayActions(host: app) }

    /// An active program runs today and is not paused for the rest of it (`GTGStats.dueToday`).
    private var hasGTGToday: Bool {
        !GTGStats.dueToday(gtgPrograms.map { $0.snapshot(exerciseName: $0.exerciseId) }, now: .now, timeZone: app.timeZone).isEmpty
    }

    /// M7: suggest a bundled guided routine when a flexibility-goal muscle is under 10 stretch minutes this week.
    private var mobilitySuggestion: MobilitySuggestion? {
        guard mobilityDismissedOn != today else { return nil }
        var minutes: [String: Double] = [:]
        for m in app.trainingState.state?.muscles ?? [] {
            if let value = m.stretchMin7d { minutes[m.id] = value }
        }
        return MobilitySuggester.suggest(stretchMinutes: minutes, templates: RoutineTemplateCatalog.bundled)
    }

    /// Names for the exercises the listed plans use (not the whole library).
    private func exerciseNames(for plans: [PlannedWorkout]) -> [String: String] {
        let ids = Set(plans.compactMap(\.templateDoc).flatMap { $0.allItems.map(\.exerciseId) })
        var names: [String: String] = [:]
        for id in ids { names[id] = (try? Exercise.find(id: id, in: context))?.name }
        return names
    }

    var body: some View {
        NavigationStack {
            let groups = TodayPlanner.groups(on: today, from: plans)
            let week = TodayPlanner.upcoming(from: today, days: 7, plans: plans)
            let names = exerciseNames(for: week.flatMap { $0.groups.flatMap(\.variants) })
            List {
                // A grease-the-groove day: the countdown and the tick come first (notifications spec §9.7).
                if hasGTGToday {
                    Section { GTGTodayCard() }
                        .onAppear { SoundEffects.shared.preload() }
                }
                Section { MiniHeatmapCard() }
                Section("Protein") {
                    ProteinRingCard(size: 110)
                }
                if groups.isEmpty {
                    Section("Plan") {
                        Text("No plan yet. Ask Claude, then pull to refresh.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("noPlanToday")
                    }
                }
                ForEach(groups) { group in
                    PlanGroupSections(
                        group: group,
                        title: groups.count > 1 ? "Plan" : "Today's plan",
                        preferredProfileId: app.todaysProfileId(),
                        exerciseNames: names,
                        profileNames: profileNames,
                        formatter: app.formatter,
                        onSelectProfile: { app.pickTodaysProfile($0) },
                        onStart: perform { try start($0) },
                        onSkip: perform { try actions.skip($0) },
                        onRestore: perform { actions.restore($0) },
                        onEditTime: { timeTarget = $0 }
                    )
                }
                if let suggestion = mobilitySuggestion {
                    Section {
                        MobilitySuggestionCard(
                            suggestion: suggestion,
                            muscleName: { id in muscles.first { $0.id == id }?.name ?? id },
                            onStart: { startSuggested(suggestion) },
                            onDismiss: { mobilityDismissedOn = today })
                    }
                }
                Section {
                    NavigationLink {
                        UpcomingPlansView(days: week, today: today, exerciseNames: names, profileNames: profileNames,
                                          formatter: app.formatter)
                    } label: {
                        Label("This week", systemImage: "calendar")
                    }
                    Button {
                        app.startEmptyWorkout()
                    } label: {
                        Label("Start empty workout", systemImage: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("startEmptyWorkout")
                }
                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("No workouts yet").foregroundStyle(.secondary)
                    }
                    ForEach(recent) { w in
                        NavigationLink(value: w.id) { WorkoutRow(workout: w) }
                    }
                }
                if let error = app.lastSyncError {
                    Section { Text(error).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Today")
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
            .toolbar { SettingsToolbarButton() }
            .refreshable { await app.syncNow() }
            .task(id: linkedWorkouts.map(\.endedAt)) { reconcile() }
            .fullScreenCover(item: $guidedSession) { GuidedPlayerScreen(session: $0) }
            .sheet(item: $timeTarget) { plan in
                PlanTimeSheet(plan: plan, defaultReminder: app.notificationPrefs.defaultRemindBeforeMin)
            }
            .alert("Couldn't update the plan", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    /// M7: a plan whose doc is `guided: true` (and has timed items) opens the follow-along player; others start live.
    private func start(_ plan: PlannedWorkout) throws {
        if plan.statusValue == .planned, let doc = plan.templateDoc,
           GuidedEntryPolicy.startsGuided(doc, lookup: GuidedExerciseLookup(context: context).info(for:)) {
            guidedSession = try app.beginGuided(GuidedSession(name: plan.name, doc: doc, routineId: nil, plannedWorkoutId: plan.id))
            return
        }
        try actions.start(plan)
    }

    private func startSuggested(_ suggestion: MobilitySuggestion) {
        guard let template = RoutineTemplateCatalog.bundled.first(where: { $0.id == suggestion.templateId }) else { return }
        do {
            guidedSession = try app.beginGuided(GuidedSession(name: template.name, doc: template.doc, routineId: nil, plannedWorkoutId: nil))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ action: @escaping (PlannedWorkout) throws -> Void) -> (PlannedWorkout) -> Void {
        { plan in
            do {
                try action(plan)
                try context.save()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// A finished workout that references a plan marks the plan done (also covers workouts from another device).
    private func reconcile() {
        let finished = Set(linkedWorkouts.filter { $0.endedAt != nil }.compactMap(\.plannedWorkoutId))
        if PlanStatusReconciler.reconcile(plans: plans, finishedPlanIds: finished) > 0 {
            try? context.save()
            app.syncSoon()
        }
    }
}

/// Kept outside `TodayView`: `@Query(TodayView.recent)` is a circular macro reference that Xcode 27's compiler rejects.
enum TodayQueries {
    static var recent: FetchDescriptor<Workout> {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        return d
    }
}
