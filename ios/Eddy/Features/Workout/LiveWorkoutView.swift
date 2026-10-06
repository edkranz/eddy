import SwiftData
import SwiftUI

/// Full-screen live workout: a card per exercise, a row per set, rest timer bar, tools.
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
    @State private var confirmDiscard = false
    @State private var pageTarget: ExercisePageTarget?
    @State private var supersetTarget: WorkoutExercise?

    struct ExercisePageTarget: Identifiable {
        let id: String
    }

    struct PlateTarget: Identifiable {
        let id = UUID()
        var kg: Double?
    }

    var body: some View {
        Group {
            if let summary {
                WorkoutSummaryView(summary: summary, formatter: app.formatter, workoutId: session.workout.id) { app.closeFinishedWorkout() }
            } else {
                workoutBody
            }
        }
        // Finished: the success haptic (Settings → Haptics); the finish sound plays with the Finish button.
        .successHaptic(trigger: summary != nil) { old, new in !old && new }
    }

    private var workoutBody: some View {
        let exercises = session.exercises
        return NavigationStack {
            List {
                ForEach(Array(exercises.enumerated()), id: \.element.id) { exIndex, wex in
                    exerciseSection(wex, exIndex: exIndex,
                                    continuesSuperset: wex.superset != nil && exIndex > 0 && exercises[exIndex - 1].superset == wex.superset)
                }
                Section {
                    Button("Add exercise", systemImage: "plus") { addingExercise = true }
                        .accessibilityIdentifier("addExercise")
                    if exercises.count > 1 {
                        Button("Reorder exercises", systemImage: "arrow.up.arrow.down") { reordering = true }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.top, 12, for: .scrollContent)
            .navigationTitle(session.workout.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Discard", role: .destructive) { confirmDiscard = true }
                        .tint(.red)
                        .accessibilityIdentifier("discardWorkout")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Finish") { confirmFinish = true }
                        .bold()
                        .accessibilityIdentifier("finishWorkout")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                WorkoutStatsBar(startedAt: session.workout.startedAt, volumeKg: volumeKg(exercises),
                                sets: completedCount(exercises), formatter: app.formatter)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                RestTimerBar(timer: app.restTimer, step: app.notificationPrefs.restAdjustS)
            }
            .notificationPrimer()
            .task(id: exercises.map(\.exerciseId)) { loadPrevious(exercises) }
            .alert("Finish workout?", isPresented: $confirmFinish) {
                Button("Finish") {
                    summary = app.finishActiveWorkout()
                    if summary != nil { SoundEffects.shared.play(.workoutDone) }
                }
                    .accessibilityIdentifier("confirmFinish")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Unticked sets are discarded.")
            }
            .alert("Discard workout?", isPresented: $confirmDiscard) {
                Button("Discard", role: .destructive) { app.discardActiveWorkout() }
                    .accessibilityIdentifier("confirmDiscard")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Nothing from this workout is saved.")
            }
            .alert("Notes", isPresented: Binding(get: { notesTarget != nil }, set: { if !$0 { notesTarget = nil } })) {
                TextField("Notes", text: $notesText)
                Button("Save") { if let t = notesTarget { try? session.setNotes(notesText, for: t) } }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $addingExercise) {
                ExercisePickerView { e in
                    _ = try? session.addExercise(e.id, restS: app.settings?.defaultRestS ?? 120)
                }
            }
            .sheet(item: $swapTarget) { wex in
                SwapExerciseView(exerciseId: wex.exerciseId, profileId: session.workout.equipmentProfileId) { newId in
                    try? session.swapExercise(wex, to: newId)
                }
            }
            .sheet(item: $plateTarget) { target in
                PlateCalculatorView(initialKg: target.kg, settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $warmupTarget) { wex in
                WarmupSheet(session: session, wex: wex, previous: previous[wex.exerciseId] ?? [],
                            settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $reordering) { ReorderExercisesView(session: session) }
            .sheet(item: $pageTarget) { ExercisePageSheet(exerciseId: $0.id) }
            .sheet(item: $supersetTarget) { wex in
                SupersetPickerSheet(
                    candidates: session.exercises.filter { $0.id != wex.id }.map {
                        .init(id: $0.id, name: session.exercise(for: $0)?.name ?? $0.exerciseId, label: $0.superset)
                    },
                    selected: session.supersetMembers(of: wex)
                ) { members in try? session.setSuperset(wex, members: members) }
            }
        }
    }

    @ViewBuilder
    /// `continuesSuperset`: the exercise before is in the same superset, so this card sits tight under it, unlabelled.
    private func exerciseSection(_ wex: WorkoutExercise, exIndex: Int, continuesSuperset: Bool) -> some View {
        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        let sets = session.sets(for: wex)
        let prev = previous[wex.exerciseId] ?? []
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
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
                    NextTargetHint(exerciseId: wex.exerciseId, units: app.formatter)
                    // M5: "Planche · step 4/8" when this exercise is a skill goal's current (or next) step.
                    SkillStepBadgeView(exerciseId: wex.exerciseId)
                    if let notes = wex.notes { Text(notes).font(.footnote).foregroundStyle(.secondary) }
                }
                .padding(.leading, 56)
            }
            .listRowBackground(SupersetRowBackground(label: wex.superset))
            ForEach(Array(sets.enumerated()), id: \.element.id) { setIndex, set in
                let typeIndex = Self.typeIndex(of: set, in: sets)
                SetRowView(set: set, label: Self.label(for: set, in: sets), tracking: tracking,
                           previous: PreviousPerformance.match(previous: prev, type: set.setType, index: typeIndex),
                           formatter: app.formatter, bands: app.settings?.bands ?? UserSettings.defaultBands,
                           idSuffix: "\(exIndex)-\(setIndex)", session: session,
                           dumbbellTotal: SetRowView.isDumbbellTotal(equipment: exercise?.equipment),
                           supersetLabel: wex.superset, showRIR: app.tracksRIR) {
                    // The rest-over alert names the next set by the Live Activity's cursor (notifications §8.3).
                    app.startRest(after: wex, in: session)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { try? session.removeSet(set) }
                }
            }
            Button("Add set", systemImage: "plus") { _ = try? session.addSet(to: wex) }
                .font(.subheadline)
                .accessibilityIdentifier("addSet-\(exIndex)")
                .listRowBackground(SupersetRowBackground(label: wex.superset))
        } header: {
            if let s = wex.superset, !continuesSuperset { SupersetLabel(label: s) }
        }
        .listSectionSpacing(wex.superset == nil ? .default : .compact)
    }

    private func exerciseMenu(_ wex: WorkoutExercise, exIndex: Int, tracking: TrackingType, sets: [WorkoutSet],
                              prev: [SetSnapshot]) -> some View {
        Menu {
            Button("Notes", systemImage: "note.text") { notesText = wex.notes ?? ""; notesTarget = wex }
            Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapTarget = wex }
            if tracking == .weightReps {
                Button("Plate calculator", systemImage: "circle.grid.2x1") {
                    plateTarget = PlateTarget(kg: sets.last(where: { $0.weightKg != nil })?.weightKg ?? prev.last?.weightKg)
                }
                Button("Warm-up sets", systemImage: "flame") { warmupTarget = wex }
            }
            Menu("Rest timer") {
                ForEach([0, 30, 60, 90, 120, 150, 180, 240, 300], id: \.self) { s in
                    Button(s == 0 ? "Off" : UnitFormatter.duration(Double(s))) { try? session.setRest(s, for: wex) }
                }
            }
            if session.exercises.count > 1 {
                Button("Add to superset…", systemImage: "link") { supersetTarget = wex }
            }
            if wex.superset != nil {
                Button("Remove from superset") { try? session.removeFromSuperset(wex) }
            }
            Button("Remove exercise", systemImage: "trash", role: .destructive) { try? session.removeExercise(wex) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3)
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

    private func completedCount(_ exercises: [WorkoutExercise]) -> Int {
        exercises.reduce(0) { $0 + session.sets(for: $1).filter(\.isCompleted).count }
    }

    private func volumeKg(_ exercises: [WorkoutExercise]) -> Double {
        WorkoutStatsBar.volumeKg(exercises.flatMap { session.sets(for: $0) })
    }

    /// Position of the set among sets of the same kind (warm-ups vs everything else).
    static func typeIndex(of set: WorkoutSet, in sets: [WorkoutSet]) -> Int {
        let isWarmup = set.setType == .warmup
        return sets.filter { ($0.setType == .warmup) == isWarmup }.firstIndex { $0.id == set.id } ?? 0
    }

    /// "1", "2"… for working sets; "W", "D", "F", "N" for the other types.
    static func label(for set: WorkoutSet, in sets: [WorkoutSet]) -> String {
        guard set.setType == .normal else { return set.setType.shortLabel }
        let normals = sets.filter { $0.setType == .normal }
        return "\((normals.firstIndex { $0.id == set.id } ?? 0) + 1)"
    }
}

/// Sticky bar under the navigation bar: duration, volume and completed sets (as in Hevy).
struct WorkoutStatsBar: View {
    let startedAt: Date
    let volumeKg: Double
    let sets: Int
    let formatter: UnitFormatter

    /// Completed weight × reps, in kg.
    static func volumeKg(_ sets: [WorkoutSet]) -> Double {
        sets.filter(\.isCompleted).reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            stat("Duration") { Text(startedAt, style: .timer) }
            stat("Volume") { Text(formatter.format(kg: volumeKg)) }
            stat("Sets") { Text("\(sets)") }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workoutStats")
    }

    private func stat(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            value().font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Bottom bar with the rest countdown (running or paused). Pause pauses only the rest, not the workout clock.
struct RestTimerBar: View {
    let timer: RestTimerController
    /// The +/− step (`notifications.live_workout.rest_adjust_s`, also used by the Live Activity).
    var step = 15

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if timer.state.isActive(at: context.date) {
                HStack(spacing: 12) {
                    Text(UnitFormatter.duration(timer.state.remaining(at: context.date)))
                        .font(.title2.bold()).monospacedDigit()
                        .foregroundStyle(timer.state.isPaused ? .secondary : .primary)
                        .accessibilityIdentifier("restRemaining")
                    Spacer()
                    Button("−\(step)") { timer.adjust(by: -step) }.buttonStyle(.bordered)
                    Button("+\(step)") { timer.adjust(by: step) }.buttonStyle(.bordered)
                    Button {
                        timer.togglePause()
                    } label: {
                        Image(systemName: timer.state.isPaused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(timer.state.isPaused ? "Resume rest" : "Pause rest")
                    .accessibilityIdentifier("pauseRest")
                    Button("Skip") { timer.skip() }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("skipRest")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("restTimer")
            }
        }
    }
}

/// Drag-to-reorder list of the workout's exercises.
struct ReorderExercisesView: View {
    let session: WorkoutSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(session.exercises) { wex in
                    Text(session.exercise(for: wex)?.name ?? wex.exerciseId)
                }
                .onMove { from, to in try? session.moveExercises(from: from, to: to) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
