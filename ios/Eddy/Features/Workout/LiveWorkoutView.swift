import SwiftData
import SwiftUI

/// Full-screen live workout (Grey Ledger §9): a top bar ([⌄] to minimise, ··· with Discard, the name, [FINISH]), the
/// telemetry strip, a card per exercise with its set table and the current set inverse (a superset's cards sit on one
/// tray under its title), and the floating rest card.
struct LiveWorkoutView: View {
    let session: WorkoutSession
    @Environment(AppModel.self) private var app

    @State private var previous: [String: [SetSnapshot]] = [:]
    @State private var summary: WorkoutSummary?
    @State private var addingExercise = false
    @State private var reordering = false
    @State private var swapTarget: WorkoutExercise?
    @State private var plateTarget: PlateTarget?
    @State private var warmupTarget: WorkoutExercise?
    @State private var notesTarget: WorkoutExercise?
    @State private var notesText = ""
    @State private var confirmFinish = false
    /// The finish question's message: how many sets are unticked (`FinishCheck`).
    @State private var finishMessage = ""
    @State private var confirmDiscard = false
    @State private var pageTarget: ExercisePageTarget?
    @State private var supersetTarget: WorkoutExercise?
    /// The rest panel's height (0 while no rest runs).
    @State private var restBarHeight: CGFloat = 0
    /// The screen's height without the keyboard, and how much of it the keyboard takes now.
    @State private var fullHeight: CGFloat = 0
    @State private var keyboardOverlap: CGFloat = 0
    /// The row to scroll to after a tick; `serial` makes a repeat of the same target scroll again.
    @State private var rowScroll: RowScroll?
    /// Each exercise's own rep range (its settings), shown when the plan's sets carry none.
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil && ($0.repsMin != nil || $0.repsMax != nil) })
    private var rangeSettings: [ExerciseSettings]
    private var storedRanges: [String: (min: Int?, max: Int?)] {
        Dictionary(rangeSettings.map { ($0.exerciseId, (min: $0.repsMin, max: $0.repsMax)) }, uniquingKeysWith: { a, _ in a })
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eddyPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    /// Skill-step badges for every exercise from one set of queries (was 3 queries per exercise).
    var skillBadges = SkillStepBadges()   // internal: a private one would make the memberwise init private

    struct ExercisePageTarget: Identifiable {
        let id: String
    }

    struct RowScroll: Equatable {
        let target: UUID
        let serial: Int
    }

    struct PlateTarget: Identifiable {
        let id = UUID()
        var kg: Double?
    }

    var body: some View {
        Group {
            if let summary {
                WorkoutSummaryView(summary: summary, formatter: app.formatter, workoutId: session.workout.id,
                                   onNotes: { text in try? session.setWorkoutNotes(text) }) { app.closeFinishedWorkout() }
            } else {
                workoutBody
            }
        }
        // Finished: the success haptic (Settings → Haptics); the finish sound plays with the Finish button.
        .successHaptic(trigger: summary != nil) { old, new in !old && new }
    }

    private var workoutBody: some View {
        let exercises = session.exercises
        let current = currentSetId(exercises)
        let runs = SupersetGrouping.runs(exercises.map(\.superset))
        // Read once per body, not once per row.
        let rows = RowSettings(formatter: app.formatter, showRIR: app.tracksRIR, bands: app.settingsSnapshot.bands,
                               skillBadges: skillBadges.byExercise)
        return NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { exIndex, wex in
                        exerciseSection(wex, exIndex: exIndex, currentSetId: current, rows: rows, run: runs[exIndex])
                    }
                    Section {
                        EddyAddButton("Add exercise") { addingExercise = true }
                            .padding(.top, EddyLayout.cardGap)
                            .accessibilityIdentifier("addExercise")
                        if exercises.count > 1 {
                            Button { reordering = true } label: { Text("Reorder exercises").eddyText(.label) }
                                .foregroundStyle(.ink)
                                .frame(maxWidth: .infinity, minHeight: EddyLayout.minTap)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(.horizontal, 0)
                }
                // A tick scrolls the next set (the inverse row) into the middle of the screen.
                .onChange(of: rowScroll) { _, scroll in
                    guard let scroll else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(scroll.target, anchor: .center) }
                }
                // A hold starting, or switching to the other side's row: its set and the panel under it come into view.
                .onChange(of: app.holdTimer.state.currentSetId) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.3)) }
                }
            }
            .eddyList()
            // PR toasts, under the top bar (on the list, so the bar's buttons stay free).
            .overlay(alignment: .top) { PRToastOverlay(tracker: app.achievements) }
            .environment(\.defaultMinListRowHeight, 0)
            // The number pad has no return key: the first scroll puts it away.
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(session.workout.name)
            .diagnosticsScreen("Live workout")
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    topBar
                    WorkoutStatsBar(startedAt: session.workout.startedAt, sets: exercises.flatMap { session.sets(for: $0) },
                                    exercises: exercises.count, formatter: rows.formatter)
                    if let notice = session.coachChangeNotice {
                        CoachChangedBanner(notice: notice, onShow: scrollToCoachChange) { session.dismissCoachChangeNotice() }
                    }
                }
                .background(palette.paper)
            }
            // The rest panel stays where it is when the keyboard comes up: the keyboard covers it instead of lifting
            // it, and the list keeps the whole space above the keyboard for the set being typed. The screen shrinks
            // by the keyboard's height; the panel moves down by as much, and the list's bottom inset is the part of
            // the panel still showing.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: max(0, restBarHeight - keyboardOverlap))
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    RestTimerBar(timer: app.restTimer, step: app.notificationPrefs.restAdjustS)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { restBarHeight = $0 }
                .offset(y: keyboardOverlap)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                fullHeight = max(fullHeight, height)
                keyboardOverlap = max(0, fullHeight - height)
            }
            .notificationPrimer()
            .keepsScreenAwake(rest: app.restTimer.state, hold: app.holdTimer.state)
            .task(id: exercises.map(\.exerciseId)) { loadPrevious(exercises) }
            // Typing is saved after a pause; leaving the app saves it now.
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { session.flushPendingEdits() }
            }
            .alert("Finish workout?", isPresented: $confirmFinish) {
                Button("Finish") { finish() }
                    .accessibilityIdentifier("confirmFinish")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(finishMessage)
            }
            .alert("Discard workout?", isPresented: $confirmDiscard) {
                Button("Discard", role: .destructive) { app.discardActiveWorkout() }
                    .accessibilityIdentifier("confirmDiscard")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Nothing from this workout is saved.")
            }
            .alert("Notes", isPresented: $notesTarget.isPresent) {
                TextField("Notes", text: $notesText)
                Button("Save") { if let t = notesTarget { try? session.setNotes(notesText, for: t) } }
                Button("Cancel", role: .cancel) {}
            }
            .eddySheet(isPresented: $addingExercise) {
                ExercisePickerView { e in
                    _ = try? session.addExercise(e.id)
                }
            }
            .eddySheet(item: $swapTarget) { wex in
                SwapExerciseView(exerciseId: wex.exerciseId, profileId: session.workout.equipmentProfileId) { newId in
                    try? session.swapExercise(wex, to: newId)
                }
            }
            .eddySheet(item: $plateTarget) { target in
                PlateCalculatorView(initialKg: target.kg, settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium, .large])
            }
            .eddySheet(item: $warmupTarget) { wex in
                WarmupSheet(session: session, wex: wex, previous: previous[wex.exerciseId] ?? [],
                            settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium])
            }
            .eddySheet(isPresented: $reordering) { ReorderExercisesView(session: session) }
            .eddySheet(item: $pageTarget) { ExercisePageSheet(exerciseId: $0.id) }
            .eddySheet(item: $supersetTarget) { wex in
                SupersetPickerSheet(
                    candidates: session.exercises.filter { $0.id != wex.id }.map {
                        .init(id: $0.id, name: session.exercise(for: $0)?.name ?? $0.exerciseId, label: $0.superset)
                    },
                    selected: session.supersetMembers(of: wex)
                ) { members in try? session.setSuperset(wex, members: members) }
            }
        }
    }

    /// `[⌄]` outline (minimise) and the workout's `···` menu, the name in `label`, `[FINISH]` inverse. At accessibility
    /// sizes the name gets its own line above the buttons.
    private var topBar: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    workoutName.lineLimit(2)
                    HStack(spacing: 8) {
                        minimiseButton
                        workoutMenu
                        Spacer(minLength: 4)
                        finishButton
                    }
                }
            } else {
                HStack(spacing: 8) {
                    minimiseButton
                    workoutMenu
                    Spacer(minLength: 4)
                    workoutName.lineLimit(1)
                    Spacer(minLength: 4)
                    finishButton
                }
            }
        }
        .padding(.horizontal, EddyLayout.gutter)
    }

    private var workoutName: some View {
        Text(session.workout.name)
            .eddyText(.label)
            .accessibilityAddTraits(.isHeader)
    }

    /// Hides the workout behind the resume bar (above the tab bar); the clock, the rest and the Live Activity go on.
    private var minimiseButton: some View {
        Button { app.minimiseWorkout() } label: {
            Image(systemName: "chevron.down")
        }
        .buttonStyle(.eddy(.secondary, size: .small))
        .accessibilityLabel("Minimise workout")
        .accessibilityIdentifier("minimiseWorkout")
    }

    /// The workout's own actions; Discard (behind its confirmation) lives here, away from ⌄ and [FINISH].
    private var workoutMenu: some View {
        EddyMoreMenu("Workout options") {
            Button("Add exercise", systemImage: "plus") { addingExercise = true }
            if session.exercises.count > 1 {
                Button("Reorder exercises", systemImage: "arrow.up.arrow.down") { reordering = true }
            }
            restMenu
            Divider()
            Button("Discard workout", systemImage: "trash", role: .destructive) { confirmDiscard = true }
                .eddyMenuTint()
                .accessibilityIdentifier("discardWorkout")
        }
        .accessibilityIdentifier("workoutMenu")
    }

    /// "Rest · 2:00": the workout's default rest, for every exercise without a rest of its own (an exercise's ···
    /// sets its own). Starts as the routine's default, else Settings'.
    private var restMenu: some View {
        let current = session.workoutRestS ?? app.defaultRestS
        return Menu("Rest · \(RestDefaults.label(current))", systemImage: "timer") {
            Picker("Rest for every exercise", selection: Binding(get: { current },
                                                                 set: { try? session.setWorkoutRest($0) })) {
                ForEach(Self.restChoices(including: current), id: \.self) { Text(RestDefaults.label($0)).tag($0) }
            }
        }
        .accessibilityIdentifier("workoutRest")
    }

    /// The rest menus' choices, with `current` kept selectable when it is not one of them.
    static func restChoices(including current: Int?) -> [Int] {
        guard let current, !RestDefaults.choices.contains(current) else { return RestDefaults.choices }
        return (RestDefaults.choices + [current]).sorted()
    }

    /// Every set ticked: finishes at once. Otherwise asks first (`FinishCheck`).
    private var finishButton: some View {
        EddyButton("Finish", size: .small, fullWidth: false) {
            let sets = session.exercises.flatMap { session.sets(for: $0) }
            switch FinishCheck.decide(totalSets: sets.count, completedSets: sets.filter(\.isCompleted).count) {
            case .finishNow:
                finish()
            case .confirm(let message):
                finishMessage = message
                confirmFinish = true
            }
        }
        .accessibilityIdentifier("finishWorkout")
    }

    private func finish() {
        summary = app.finishActiveWorkout()
        if summary != nil { SoundEffects.shared.play(.workoutDone) }
    }

    /// The next set to do (the Live Activity's cursor): drawn as the inverse row.
    private func currentSetId(_ exercises: [WorkoutExercise]) -> UUID? {
        LiveWorkoutCursor.next(cursorInput(exercises), skipped: session.skippedSetIds)?.setId
    }

    private func cursorInput(_ exercises: [WorkoutExercise]) -> [CursorExercise] {
        exercises.map { wex in
            CursorExercise(id: wex.id, superset: wex.superset,
                           sets: session.sets(for: wex).map { CursorSet(id: $0.id, completed: $0.isCompleted, side: $0.setSide) })
        }
    }

    /// The banner was tapped: scroll to the first exercise the coach's change brought in.
    private func scrollToCoachChange() {
        guard let wex = session.exercises.first(where: \.coachChanged), let first = session.sets(for: wex).first else { return }
        rowScroll = RowScroll(target: first.id, serial: (rowScroll?.serial ?? 0) + 1)
    }

    /// After `set` is ticked: scroll to the set the cursor moves to (round-robin in a superset), if any.
    private func scrollToNext(after set: WorkoutSet) {
        guard let target = LiveWorkoutCursor.scrollTarget(afterTicking: set.id, cursorInput(session.exercises),
                                                          skipped: session.skippedSetIds) else { return }
        rowScroll = RowScroll(target: target, serial: (rowScroll?.serial ?? 0) + 1)
    }

    @ViewBuilder
    /// `run`: the exercise's place in its superset. A superset is one tray (`EddyTrayPiece`) holding its exercises'
    /// cards: the first opens it with the superset's title, each card leaves `trayGap` of tray under itself, and the
    /// last closes it. The cards keep the card column, so they line up with the cards off the tray.
    private func exerciseSection(_ wex: WorkoutExercise, exIndex: Int, currentSetId: UUID?, rows: RowSettings,
                                 run: SupersetRun?) -> some View {
        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        let sets = session.sets(for: wex)
        let prev = previous[wex.exerciseId] ?? []
        let showsWeight = Self.showsWeight(tracking: tracking, equipment: exercise?.equipment ?? [], sets: sets, previous: prev)
        let gap = Self.cardGap(exIndex: exIndex, onTray: run != nil)
        let gapBelow = run == nil ? 0 : EddyDepthMetrics.trayGap
        Section {
            if let run, run.isFirst {
                EddyTrayTopRow(gapAbove: Self.cardGap(exIndex: exIndex, onTray: false)) {
                    SupersetTitle(label: run.label, count: run.count)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center) {
                    Button { pageTarget = ExercisePageTarget(id: wex.exerciseId) } label: {
                        ExerciseCardHeader(name: exercise?.name ?? wex.exerciseId,
                                           thumbnail: ExerciseThumbnail.url(for: exercise?.media ?? []))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("exerciseName-\(exIndex)")
                    Spacer(minLength: 8)
                    exerciseMenu(wex, exIndex: exIndex, tracking: tracking, sets: sets, prev: prev)
                }
                Group {
                    NextTargetHint(exerciseId: wex.exerciseId, units: rows.formatter)
                    // The reps boxes show each set's aim; the plan's range sits here.
                    if let range = SetAim.rangeText(sets.filter { $0.setType != .warmup }.map(\.targets),
                                                stored: storedRanges[wex.exerciseId]) {
                        Text(range).eddyText(.caption).foregroundStyle(.ink2)
                    }
                    if wex.coachChanged {
                        CoachChangedMarker().accessibilityIdentifier("coachChanged-\(exIndex)")
                    }
                    // M5: "Planche · step 4/8" when this exercise is a skill goal's current (or next) step.
                    SkillStepBadgeLabel(info: rows.skillBadges[wex.exerciseId])
                    // The plan's cue (read-only) sits above the athlete's own note.
                    if let cue = wex.planNotes, !cue.isEmpty {
                        Text(Self.cueText(cue, fromPlan: session.workout.plannedWorkoutId != nil))
                            .eddyText(.caption).foregroundStyle(.ink2)
                            .accessibilityIdentifier("planNotes-\(exIndex)")
                    }
                    if let notes = wex.notes { Text(notes).eddyText(.caption).foregroundStyle(.ink2) }
                }
                .padding(.leading, 56)
                SetTableHeader(tracking: tracking, formatter: rows.formatter, showRIR: rows.showRIR, showsWeight: showsWeight)
                    .padding(.top, 8)
            }
            .padding(.top, 8 + gap)
            .listRowBackground(EddyCardPiece(position: .top, gapAbove: gap, tray: run == nil ? nil : .middle))
            .listRowSeparator(.hidden)
            ForEach(Array(sets.enumerated()), id: \.element.id) { setIndex, set in
                let typeIndex = Self.typeIndex(of: set, in: sets)
                let match = PreviousPerformance.match(previous: prev, type: set.setType, index: typeIndex)
                SetRowView(set: set, label: Self.label(for: set, in: sets), tracking: tracking,
                           previous: match,
                           formatter: rows.formatter, bands: rows.bands,
                           idSuffix: "\(exIndex)-\(setIndex)", session: session,
                           dumbbellTotal: SetRowView.isDumbbellTotal(equipment: exercise?.equipment),
                           supersetLabel: wex.superset, showsWeight: showsWeight, showRIR: rows.showRIR, isCurrent: set.id == currentSetId,
                           holdTimer: app.holdTimer,
                           onStartHold: {
                               UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                               app.startHold(set, of: wex, in: session, previous: match)
                           }) {
                    // The set is logged: the keyboard goes, so the rest panel under it shows, and the next set scrolls
                    // into view.
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    scrollToNext(after: set)
                    // The rest-over alert names the next set by the Live Activity's cursor (notifications §8.3).
                    app.startRest(after: wex, in: session)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { try? session.removeSet(set) }.eddySwipeTint()
                }
                .id(set.id)   // the scroll target after a tick
                // The running hold counts down under its set (and moves to the right side's row for the switch).
                if app.holdTimer.state.currentSetId == set.id {
                    HoldTimerPanel(timer: app.holdTimer, onTray: run != nil)
                        .listRowSeparator(.hidden)
                }
            }
            EddyAddButton("Add set") { _ = try? session.addSet(to: wex) }
            .padding(.top, 4)
            .padding(.bottom, 8 + gapBelow)
            .accessibilityIdentifier("addSet-\(exIndex)")
            .listRowBackground(EddyCardPiece(position: .bottom, tray: run.map { $0.isLast ? .bottom : .middle },
                                             gapBelow: gapBelow))
            .listRowSeparator(.hidden, edges: .bottom)
        }
        .listRowSeparatorTint(palette.hairline)
        .listSectionSeparator(.hidden)
        // The set table needs the width: 10 pt inside the card (the card column is 12 pt from the screen edges; a
        // superset's tray reaches past the column, so its cards are as wide as any other).
        .listRowInsets(.horizontal, 10)
    }

    /// Whether the exercise's hold, timed and carry rows have a kg field: any of its sets qualifies
    /// (`SetTable.showsWeight`), or already has a weight logged. Decided for the whole exercise so the rows line up under
    /// the header.
    static func showsWeight(tracking: TrackingType, equipment: [String], sets: [WorkoutSet], previous: [SetSnapshot]) -> Bool {
        sets.contains { set in
            let match = PreviousPerformance.match(previous: previous, type: set.setType, index: typeIndex(of: set, in: sets))
            return (set.weightKg ?? 0) > 0 && tracking != .bodyweightReps
                || SetTable.showsWeight(tracking: tracking, exerciseEquipment: equipment, target: set.targets, previous: match)
        } || (sets.isEmpty && SetTable.showsWeight(tracking: tracking, exerciseEquipment: equipment, target: nil, previous: previous.first))
    }

    /// The clear space above an exercise's card (or a superset's tray): a little under the top bar, a card gap under
    /// the card before. On a tray none: the title row or the card before leaves the tray's gap.
    static func cardGap(exIndex: Int, onTray: Bool) -> CGFloat {
        onTray ? 0 : exIndex == 0 ? 4 : EddyLayout.cardGap + 4
    }

    private func exerciseMenu(_ wex: WorkoutExercise, exIndex: Int, tracking: TrackingType, sets: [WorkoutSet],
                              prev: [SetSnapshot]) -> some View {
        EddyMoreMenu("Exercise options") {
            Button("Notes", systemImage: "note.text") { notesText = wex.notes ?? ""; notesTarget = wex }
            Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapTarget = wex }
            if tracking == .weightReps {
                Button("Plate calculator", systemImage: "circle.grid.2x1") {
                    let kg = sets.reversed().lazy.compactMap { $0.weightKg ?? $0.targetWeightKg }.first
                    plateTarget = PlateTarget(kg: kg ?? prev.last?.weightKg)
                }
                Button("Warm-up sets", systemImage: "flame") { warmupTarget = wex }
            }
            // The exercise's own rest, or the workout's default ("Rest" in the workout's ···).
            Menu("Rest timer · \(RestDefaults.label(session.rest(for: wex, defaultRestS: app.defaultRestS)))") {
                Picker("Rest timer", selection: Binding(get: { wex.restS }, set: { try? session.setRest($0, for: wex) })) {
                    Text("Workout default (\(RestDefaults.label(session.workoutRestS ?? app.defaultRestS)))").tag(Int?.none)
                    ForEach(Self.restChoices(including: wex.restS), id: \.self) { Text(RestDefaults.label($0)).tag(Int?.some($0)) }
                }
            }
            if session.exercises.count > 1 {
                Button("Add to superset…", systemImage: "link") { supersetTarget = wex }
            }
            if wex.superset != nil {
                Button("Remove from superset") { try? session.removeFromSuperset(wex) }
            }
            Button("Remove exercise", systemImage: "trash", role: .destructive) { try? session.removeExercise(wex) }
                .eddyMenuTint()
        }
        .accessibilityIdentifier("exerciseMenu-\(exIndex)")
    }

    private func loadPrevious(_ exercises: [WorkoutExercise]) {
        for wex in exercises where previous[wex.exerciseId] == nil {
            let sets = (try? PreviousPerformance.lastSets(
                exerciseId: wex.exerciseId, excludingWorkoutId: session.workout.id, in: session.context)) ?? []
            previous[wex.exerciseId] = sets
            app.activityPrevious[wex.exerciseId] = sets   // the Live Activity's "Last:" line
        }
        app.refreshWorkoutActivity()
    }

    /// The settings every row uses, read once per body.
    struct RowSettings {
        let formatter: UnitFormatter
        let showRIR: Bool
        let bands: [BandSpec]
        let skillBadges: [String: SkillStepBadgeInfo]
    }

    /// Position of the set among sets of the same kind (warm-ups vs everything else).
    static func typeIndex(of set: WorkoutSet, in sets: [WorkoutSet]) -> Int {
        let isWarmup = set.setType == .warmup
        return sets.filter { ($0.setType == .warmup) == isWarmup }.firstIndex { $0.id == set.id } ?? 0
    }

    /// "1", "2"… for working sets; "W", "D", "F", "N" for the other types.
    /// A plan or routine item's cue, named for where it came from: "Plan · Slow tempo", "Routine · Slow tempo".
    static func cueText(_ cue: String, fromPlan: Bool) -> String {
        "\(fromPlan ? "Plan" : "Routine") · \(cue)"
    }

    static func label(for set: WorkoutSet, in sets: [WorkoutSet]) -> String {
        guard set.setType == .normal else { return set.setType.shortLabel }
        let normals = sets.filter { $0.setType == .normal }
        return "\((normals.firstIndex { $0.id == set.id } ?? 0) + 1)"
    }
}

/// The telemetry strip under the top bar: Time, Vol, Sets, Ex on one card with dotted dividers (Grey Ledger §7.6). It
/// sums the sets itself, so a weight typed into a set redraws this strip and that row, not the whole workout.
struct WorkoutStatsBar: View {
    let startedAt: Date
    let sets: [WorkoutSet]
    var exercises: Int = 0
    let formatter: UnitFormatter

    /// Completed weight × reps, in kg.
    static func volumeKg(_ sets: [WorkoutSet]) -> Double {
        sets.filter(\.isCompleted).reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
    }

    var body: some View {
        let volumeKg = Self.volumeKg(sets)
        let completed = sets.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
        HStack(spacing: 0) {
            stat("Time", leading: true) { Text(startedAt, style: .timer) }
            EddyRule(.dotted, axis: .vertical)
            stat("Vol \(formatter.weightUnit)") { Text(NumberText.short(formatter.displayWeight(volumeKg), maxFractionDigits: 0)) }
            EddyRule(.dotted, axis: .vertical)
            stat("Sets") { Text("\(completed)") }
            EddyRule(.dotted, axis: .vertical)
            stat("Ex") { Text("\(exercises)") }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .background { EddyCardSurface() }
        .padding(.horizontal, EddyLayout.cardMargin)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workoutStats")
    }

    private func stat(_ title: String, leading: Bool = false, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).eddyText(.micro).foregroundStyle(.ink2)
            value().eddyText(.stat).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 6)
        .padding(.leading, leading ? 0 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The rest card (Grey Ledger §7.10, Ledger depth): a raised inverse card floating over the bottom of the workout:
/// "REST" and the next set, pause, the `timer` with its total, a thin progress bar, then [−15] [+15] and [SKIP]. Pause
/// pauses only the rest, not the workout clock.
///
/// The countdown and the bar are drawn by the system from the rest's end date (`Text(timerInterval:)`,
/// `ProgressView(timerInterval:)`), like the Live Activity: the card's body runs when the rest starts, pauses, resumes,
/// moves by ±N s or ends, never once a second. `RestTimerController` ends the rest at its end date, which takes the card
/// away.
struct RestTimerBar: View {
    let timer: RestTimerController
    /// The +/− step (`notifications.live_workout.rest_adjust_s`, also used by the Live Activity).
    var step = 15
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        // No rest running: nothing at all.
        let now = Date.now   // one read: two could straddle a clock step and make an invalid range (a trap)
        if let clock = Self.Clock(timer.state, now: now) { panel(clock) }
    }

    /// What the card draws for a rest, fixed until the rest changes: the countdown's range (running) or its frozen
    /// remaining time (paused), and the total.
    struct Clock: Equatable {
        /// The countdown: `start...end`; paused, frozen at `pausedAt` (= `start`).
        var range: ClosedRange<Date>
        /// The whole rest, `end - total ... end`: the bar fills over it.
        var fullRange: ClosedRange<Date>
        var paused: Bool
        var total: TimeInterval

        init?(_ state: RestTimerState, now: Date) {
            guard state.isActive(at: now) else { return nil }
            let remaining = state.remaining(at: now)
            total = max(state.totalSeconds, remaining, 1)
            paused = state.isPaused
            let end = now.addingTimeInterval(remaining)
            range = now...max(now, end)
            fullRange = end.addingTimeInterval(-total)...max(now, end)
        }

        /// A running countdown to `end` over `total` seconds (a hold's side, the switch between sides).
        init(end: Date, total: TimeInterval, now: Date) {
            let remaining = max(0, end.timeIntervalSince(now))
            self.total = max(total, remaining, 1)
            paused = false
            range = now...max(now, end)
            fullRange = end.addingTimeInterval(-self.total)...max(now, end)
        }

        var remaining: TimeInterval { range.upperBound.timeIntervalSince(range.lowerBound) }

        /// "01:24", counted down by the system (frozen while paused). The system draws "1:24"; a rest under 10 minutes
        /// (nearly every one) gets the leading 0 the `timer` role's mm:ss asks for. A longer one shows "12:34", and
        /// "9:59" once it passes 10 minutes, until the rest next changes.
        var countdown: Text {
            let timer = Text(timerInterval: range, pauseTime: paused ? range.lowerBound : nil, countsDown: true)
            return remaining < 600 ? Text("0\(timer)") : timer
        }
    }

    private func panel(_ clock: Clock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                let next = Self.shortDetail(timer.detail)
                let title = Text(clock.paused ? "Rest · paused" : "Rest")
                let rest = Text(verbatim: next.isEmpty ? "" : " · " + next)
                    .foregroundStyle(palette.inverseFg.opacity(0.7))
                Text("\(title)\(rest)")
                    .eddyText(.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    timer.togglePause()
                } label: {
                    Image(systemName: clock.paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.eddy(.secondary, size: .small))
                .accessibilityLabel(clock.paused ? "Resume rest" : "Pause rest")
                .accessibilityIdentifier("pauseRest")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                clock.countdown
                    .eddyText(.timer)
                    .monospacedDigit()
                    .foregroundStyle(palette.inverseFg.opacity(clock.paused ? 0.6 : 1))
                    .accessibilityLabel("Rest remaining")
                    .accessibilityValue(clock.countdown)
                    .accessibilityIdentifier("restRemaining")
                Text("/ " + TimeText.paddedClock(clock.total, rounding: .up)).eddyText(.caption).foregroundStyle(palette.inverseFg.opacity(0.7))
                Spacer(minLength: 0)
            }
            RestProgressLine(clock: clock)
                .padding(.bottom, 6)
            // Accessibility sizes: [SKIP] gets its own full-width line under [−15] [+15].
            if typeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { adjustButtons }
                    skipButton
                }
            } else {
                HStack(spacing: 8) {
                    adjustButtons
                    skipButton
                }
            }
        }
        .foregroundStyle(palette.inverseFg)
        .environment(\.eddyOnInverse, true)
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background { EddyFloatingSurface() }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("restTimer")
    }

    @ViewBuilder
    private var adjustButtons: some View {
        EddyButton("−\(step)", kind: .secondary, size: .small) { timer.adjust(by: -step) }
            .accessibilityLabel("Minus \(step) seconds")
        EddyButton("+\(step)", kind: .secondary, size: .small) { timer.adjust(by: step) }
            .accessibilityLabel("Plus \(step) seconds")
    }

    private var skipButton: some View {
        EddyButton("Skip") { timer.skip() }
            .accessibilityIdentifier("skipRest")
    }

    /// The elapsed share of the rest, 0…1.
    static func progress(remaining: TimeInterval, total: TimeInterval) -> Double {
        guard total > 0, remaining.isFinite else { return 0 }
        return min(max((total - remaining) / total, 0), 1)
    }

    /// The next set, short: "next Bench Press · set 2/3" from the timer's "Next: Bench Press · set 2/3 · 62.5 kg × 8"
    /// (the long line still names the set in the rest-over alert).
    static func shortDetail(_ detail: String) -> String {
        let body = detail.hasPrefix("Next: ") ? String(detail.dropFirst(6)) : detail
        let parts = body.components(separatedBy: " · ").filter { !$0.isEmpty }
        guard let name = parts.first else { return "" }
        return (["next " + name] + parts.dropFirst().prefix(1)).joined(separator: " · ")
    }
}

/// The rest's progress: a thin bar, the elapsed part in the inverse text colour over a raised track. Running, the
/// system fills it from the rest's dates; paused, it stands still.
struct RestProgressLine: View {
    let clock: RestTimerBar.Clock
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        Group {
            if clock.paused {
                ProgressView(value: RestTimerBar.progress(remaining: clock.remaining, total: clock.total))
            } else {
                ProgressView(timerInterval: clock.fullRange, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            }
        }
        .progressViewStyle(.linear)
        .tint(palette.inverseFg)
        .background(palette.inverseRaised)
        .frame(height: 4)
        .clipShape(EddyShape.tag)
        .accessibilityHidden(true)
    }
}

/// Drag-to-reorder list of the workout's exercises.
struct ReorderExercisesView: View {
    let session: WorkoutSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    // One row per piece: a superset is a single row holding its exercises, so it drags as a unit.
                    let exercises = session.exercises
                    let labels = exercises.map(\.superset)
                    let pieces = SupersetGrouping.segments(labels).map { Array(exercises[$0]) }
                    ForEach(pieces, id: \.first?.id) { piece in
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(piece) { wex in
                                Text(session.exercise(for: wex)?.name ?? wex.exerciseId).eddyText(.body)
                            }
                            if let label = piece.first?.superset, piece.count > 1 {
                                Text("Superset \(label)").eddyText(.label)
                            }
                        }
                    }
                    .onMove { from, to in
                        let move = SupersetGrouping.expandMove(labels, fromPieces: from, toPiece: to)
                        try? session.moveExercises(from: move.source, to: move.destination)
                    }
                }
            }
            .eddyList()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .toolbar {
                EddyConfirmItem("Done") { dismiss() }
            }
        }
    }
}
