import SwiftData
import SwiftUI

/// Today (Grey Ledger §9): the GTG section, a summary grid, Claude's planned workout(s) with Start / Skip and their
/// exercises, recovery, protein, the week ahead and recent workouts, as cards on paper (stats as tiles).
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(TodayQueries.recent) private var recent: [Workout]
    /// Plans from the day before yesterday on: Today shows today and the week ahead (`reconcile` fetches what it needs).
    @Query(TodayQueries.plans) private var plans: [PlannedWorkout]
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
        Exercise.names(for: plans.compactMap(\.templateDoc).flatMap { $0.allItems.map(\.exerciseId) }, in: context)
    }

    var body: some View {
        EddyTabStack {
            let groups = TodayPlanner.groups(on: today, from: plans)
            let week = TodayPlanner.upcoming(from: today, days: 7, plans: plans)
            let names = exerciseNames(for: week.flatMap { $0.groups.flatMap(\.variants) })
            // Read once per body: each is used by several sections and rows.
            let formatter = app.formatter
            let timeZone = app.timeZone
            let preferredProfileId = groups.isEmpty ? nil : app.todaysProfileId()
            let showsGTG = hasGTGToday
            // A skipped plan can't come back on a rest day (the server refuses it: `rest_conflict`).
            let restDay = TodayPlanner.hasLiveRestDay(on: today, in: plans)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    // A grease-the-groove day: the countdown and the tick come first (notifications spec §9.7).
                    if showsGTG {
                        GTGTodayCard()
                            .onAppear { SoundEffects.shared.preload() }
                    }
                    TodaySummaryGrid()
                        .padding(.horizontal, EddyLayout.cardMargin)
                        .padding(.bottom, EddyLayout.cardGap)
                    if groups.isEmpty {
                        EddySection("Plan") {
                            AskAgentRow()
                        }
                    }
                    ForEach(groups) { group in
                        let title = groups.count > 1 ? "Plan" : "Today's plan"
                        let first = group.variants[0]
                        switch first.kindValue {
                        case .rest:
                            RestPlanCard(plan: first, title: title, gtgPaused: app.notificationPrefs.gtgPauseOnRestDays)
                        case .run:
                            RunPlanCardContainer(plan: first, plans: plans, timeZone: timeZone) { activity, candidates in
                                RunPlanCard(
                                    plan: first,
                                    title: title,
                                    activity: activity,
                                    candidates: candidates,
                                    units: formatter.system,
                                    timeZone: timeZone,
                                    onMarkDone: { perform { try actions.markRunDone($0) }(first) },
                                    onSkip: { perform { try actions.skip($0) }(first) },
                                    onRestore: restDay ? nil : { perform { try actions.restore($0) }(first) },
                                    onLink: { run in perform { try actions.linkRun($0, to: run, timeZone: timeZone) }(first) },
                                    onUnlink: { perform { try actions.unlinkRun($0) }(first) },
                                    onEditTime: { timeTarget = first })
                            }
                        case .strength, nil:
                            PlanGroupSections(
                                group: group,
                                title: title,
                                preferredProfileId: preferredProfileId,
                                exerciseNames: names,
                                profileNames: profileNames,
                                formatter: formatter,
                                onSelectProfile: { app.pickTodaysProfile($0) },
                                onStart: perform { try start($0) },
                                onSkip: perform { try actions.skip($0) },
                                onRestore: restDay ? nil : perform { try actions.restore($0) },
                                onEditTime: { timeTarget = $0 }
                            )
                        }
                    }
                    if let suggestion = mobilitySuggestion {
                        EddySection("Stretch dose") {
                            MobilitySuggestionCard(
                                suggestion: suggestion,
                                muscleName: { id in muscles.first { $0.id == id }?.name ?? id },
                                onStart: { startSuggested(suggestion) },
                                onDismiss: { mobilityDismissedOn = today })
                        }
                    }
                    EddySection("Recovery") { MiniHeatmapCard() }
                    EddySection("Protein") { ProteinRingCard(size: 110) }
                    EddySection("Training") {
                        VStack(spacing: 0) {
                            NavigationLink {
                                UpcomingPlansView(days: week, today: today, exerciseNames: names,
                                                  profileNames: profileNames, formatter: formatter)
                            } label: {
                                linkRow("This week")
                            }
                            .buttonStyle(.plain)
                            EddyRule(.dotted)
                            Button {
                                app.startEmptyWorkout()
                            } label: {
                                linkRow("Start empty workout", glyph: "+")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("startEmptyWorkout")
                        }
                    }
                    EddySection("Recent workouts") {
                        VStack(alignment: .leading, spacing: 0) {
                            if recent.isEmpty {
                                Text("No workouts yet").eddyText(.body).foregroundStyle(.ink2)
                            }
                            ForEach(Array(recent.enumerated()), id: \.element.id) { index, w in
                                if index > 0 { EddyRule(.dotted) }
                                NavigationLink(value: w.id) {
                                    HStack {
                                        WorkoutRow(workout: w, timeZone: timeZone)
                                        Spacer(minLength: 8)
                                        Text("›").eddyText(.body).foregroundStyle(.ink2).accessibilityHidden(true)
                                    }
                                    .padding(.vertical, EddyLayout.rowPad)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if let error = app.lastSyncError {
                        EddySection {
                            EddyWarning(error, style: .caption)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollsToTopOnTabReselect()
            .eddyScreen()
            .navigationTitle("Today")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
            .refreshable { await app.syncNow() }
            .task(id: linkedWorkouts.map(\.endedAt)) { reconcile() }
            .fullScreenCover(item: $guidedSession) { GuidedPlayerScreen(session: $0) }
            .sheet(item: $timeTarget) { plan in
                PlanTimeSheet(plan: plan, defaultReminder: app.notificationPrefs.defaultRemindBeforeMin)
                    .presentationBackground(.paper)
            }
            .alert("Couldn't update the plan", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    /// The date and Settings in `label` above the `display` title (Grey Ledger §9).
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center) {
                Text(Date.now.formatted(Date.FormatStyle(timeZone: app.timeZone).weekday(.wide).day().month(.wide)))
                    .eddyText(.label)
                    .foregroundStyle(.ink2)
                Spacer()
                SettingsToolbarButton()
                    // Flush right, where the other tabs' top bars put it (`settingsToolbar`).
                    .frame(width: EddyLayout.minTap, height: EddyLayout.minTap, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            Text("Today")
                .eddyText(.display)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, EddyLayout.gutter)
        .padding(.bottom, 8)
    }

    /// A link row: `body` text and a trailing glyph, 44 pt tall.
    private func linkRow(_ title: String, glyph: String = "›") -> some View {
        HStack {
            Text(title).eddyText(.body).foregroundStyle(.ink)
            Spacer()
            Text(glyph).eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
        }
        .frame(minHeight: EddyLayout.minTap)
        .contentShape(Rectangle())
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
        let finished = Array(Set(linkedWorkouts.filter { $0.endedAt != nil }.compactMap(\.plannedWorkoutId)))
        // Their plans may be older than the plans Today lists: fetched by id.
        let linked = (try? context.fetch(FetchDescriptor<PlannedWorkout>(
            predicate: #Predicate { $0.deletedAt == nil && finished.contains($0.id) }))) ?? []
        if PlanStatusReconciler.reconcile(plans: linked, finishedPlanIds: Set(finished)) > 0 {
            try? context.save()
            app.syncSoon()
        }
    }
}

/// Kept outside `TodayView`: `@Query(TodayView.recent)` is a circular macro reference that Xcode 27's compiler rejects.
enum TodayQueries {
    static var plans: FetchDescriptor<PlannedWorkout> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let first = TodayPlanner.localDateString(calendar.date(byAdding: .day, value: -2, to: today) ?? today,
                                                 timeZone: calendar.timeZone)
        return FetchDescriptor<PlannedWorkout>(predicate: #Predicate { $0.deletedAt == nil && $0.date >= first },
                                               sortBy: [SortDescriptor(\.date)])
    }

    /// Live Health runs from the day before yesterday on (the same day-granular bound as `plans`, so every init builds
    /// the same query).
    static var runs: FetchDescriptor<ImportedActivity> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let since = calendar.date(byAdding: .day, value: -2, to: today) ?? today
        return FetchDescriptor<ImportedActivity>(
            predicate: #Predicate { $0.deletedAt == nil && $0.type == "run" && $0.startedAt >= since },
            sortBy: [SortDescriptor(\.startedAt)])
    }

    static var recent: FetchDescriptor<Workout> {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        return d
    }
}
