import SwiftData
import SwiftUI

/// Shows which plates to load per side for a target weight.
struct PlateCalculatorView: View {
    let settings: UserSettings?
    let formatter: UnitFormatter
    @State private var targetKg: Double?

    init(initialKg: Double?, settings: UserSettings?, formatter: UnitFormatter) {
        self.settings = settings
        self.formatter = formatter
        _targetKg = State(initialValue: initialKg)
    }

    var body: some View {
        let bar = settings?.barKg ?? 20
        let plates = settings?.plates ?? UserSettings.defaultPlates
        NavigationStack {
            List {
                EddyListSection {
                    LabeledContent("Target (\(formatter.weightUnit))") {
                        WeightField(label: formatter.weightUnit, kg: $targetKg, formatter: formatter)
                            .accessibilityIdentifier("plateTarget")
                    }
                    LabeledContent("Bar", value: formatter.format(kg: bar))
                }
                if let targetKg {
                    let load = PlateCalculator.load(targetKg: targetKg, barKg: bar, plates: plates)
                    EddyListSection("Each side") {
                        if load.perSide.isEmpty {
                            Text("Empty bar").foregroundStyle(.ink2)
                        } else {
                            Text(load.perSide.map { NumberText.short(formatter.displayWeight($0), maxFractionDigits: 2) }
                                .joined(separator: " + "))
                                .eddyText(.data)
                                .accessibilityIdentifier("platesPerSide")
                        }
                        LabeledContent("Total", value: formatter.format(kg: load.totalKg))
                        if !load.isExact {
                            Text(load.remainderKg > 0
                                 ? "\(formatter.format(kg: load.remainderKg)) short: not loadable with your plates."
                                 : "Target is below the bar.")
                                .eddyText(.caption)
                                .padding(.leading, 22)
                                .overlay(alignment: .topLeading) { EddyBang() }
                        }
                    }
                }
            }
            .eddyForm()
            .navigationTitle("Plate calculator")
            .diagnosticsScreen("Plate calculator")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Generates a warm-up ramp to the first working set and inserts it.
struct WarmupSheet: View {
    let session: WorkoutSession
    let wex: WorkoutExercise
    let previous: [SetSnapshot]
    let settings: UserSettings?
    let formatter: UnitFormatter
    @Environment(\.dismiss) private var dismiss
    @State private var workingKg: Double?

    init(session: WorkoutSession, wex: WorkoutExercise, previous: [SetSnapshot], settings: UserSettings?, formatter: UnitFormatter) {
        self.session = session
        self.wex = wex
        self.previous = previous
        self.settings = settings
        self.formatter = formatter
        // The first working set's load: typed in, else the plan's.
        let firstWorking = session.sets(for: wex).lazy.filter { $0.setType != .warmup }
            .compactMap { $0.weightKg ?? $0.targetWeightKg }.first
        _workingKg = State(initialValue: firstWorking ?? previous.first { $0.type != .warmup }?.weightKg)
    }

    private var isBarbell: Bool {
        let equipment = session.exercise(for: wex)?.equipment ?? []
        return equipment.contains("barbell") || equipment.contains("ez_bar")
    }

    private var warmups: [WarmupSet] {
        guard let workingKg else { return [] }
        let plates = settings?.plates ?? UserSettings.defaultPlates
        return WarmupGenerator.generate(workingKg: workingKg, barKg: isBarbell ? (settings?.barKg ?? 20) : nil,
                                        incrementKg: isBarbell ? WarmupGenerator.barbellIncrement(plates: plates) : 2)
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    LabeledContent("Working weight (\(formatter.weightUnit))") {
                        WeightField(label: formatter.weightUnit, kg: $workingKg, formatter: formatter)
                    }
                }
                EddyListSection("Warm-up") {
                    if warmups.isEmpty { Text("Enter a working weight").foregroundStyle(.ink2) }
                    ForEach(Array(warmups.enumerated()), id: \.offset) { _, w in
                        Text("\(formatter.format(kg: w.weightKg)) × \(w.reps)").eddyText(.data)
                    }
                }
            }
            .eddyForm()
            .navigationTitle("Warm-up sets")
            .diagnosticsScreen("Warm-up sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
                EddyConfirmItem("Add", isEnabled: !warmups.isEmpty) {
                    try? session.insertWarmups(warmups, into: wex)
                    dismiss()
                }
            }
        }
    }
}

/// The swap sheet's two sections: suggested substitutes, then the rest of the library (both narrowed by the search).
enum SwapList {
    /// `matching`: library ids for the current search, in display order (every exercise when not searching).
    static func make(suggested: [SubstituteDTO], matching: [String], current: String,
                     searching: Bool) -> (suggested: [SubstituteDTO], library: [String]) {
        let matches = Set(matching)
        let shown = searching ? suggested.filter { matches.contains($0.exerciseId) } : suggested
        let shownIds = Set(shown.map(\.exerciseId))
        return (shown, matching.filter { $0 != current && !shownIds.contains($0) })
    }
}

/// Search first; suggested substitutes (server, or local muscle matching offline), then the whole library.
struct SwapExerciseView: View {
    let exerciseId: String
    let profileId: UUID?
    let onPick: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name)
    private var exercises: [Exercise]
    @State private var items: [SubstituteDTO] = []
    @State private var loading = true
    @State private var search = ""
    /// Exercise id → times logged; the shared search ranks the user's own exercises higher.
    @State private var history: [String: Int] = [:]
    /// The athlete's avoid / prefer markers: a preferred exercise leads its tier, and an avoided one is left out of the
    /// list, the search and the suggestions (the library is where avoided exercises are managed).
    @State private var preferences: [String: ExercisePreference] = [:]
    /// The library as values (`ExerciseLibraryIndex`), and the last ranked search: the library screen's search, so a
    /// keystroke ranks ~1,000 exercises once, off the main actor after a pause, instead of rebuilding and ranking them
    /// on the main actor in every render.
    @State private var library = ExerciseLibrarySnapshot()
    @State private var ranked: (text: String, ids: [String])?

    var body: some View {
        let shown = library.orBuilt(from: exercises)
        let searching = !ExerciseSearch.tokens(search).isEmpty
        // While the first ranking of a search runs, the previous one (or the whole library) stays.
        let allowed = ExerciseFilter.results(ExerciseQuery(), in: shown.candidates, preferences: preferences, includeAvoided: false)
        let matching = searching ? ranked?.ids ?? allowed : allowed
        let byId = shown.byId
        let list = SwapList.make(suggested: items, matching: matching, current: exerciseId,
                                 searching: searching && ranked != nil)
        NavigationStack {
            List {
                if loading || !list.suggested.isEmpty {
                    EddyListSection("Suggested") {
                        if loading { ProgressView().frame(maxWidth: .infinity) }
                        ForEach(list.suggested, id: \.exerciseId) { s in
                            row(id: s.exerciseId, name: s.name, media: byId[s.exerciseId]?.media
                                ?? (try? Exercise.find(id: s.exerciseId, in: context))?.media ?? [])
                        }
                    }
                }
                EddyListSection(searching ? "Results" : "All exercises") {
                    ForEach(list.library, id: \.self) { id in
                        if let e = byId[id] { row(id: e.id, name: e.name, media: e.media) }
                    }
                    if list.library.isEmpty && list.suggested.isEmpty && !loading {
                        EddyEmptyRow("No matches")
                    }
                }
            }
            .eddyList()
            .background { ExerciseLibraryIndex(library: $library) }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
            .task(id: ExerciseRanking.Key(query: ExerciseQuery(text: search), generation: library.generation,
                                          historyCount: history.count, preferences: preferences)) {
                if ExerciseSearch.tokens(search).isEmpty { ranked = nil; return }
                let text = search
                if let ids = await ExerciseRanking.rank(ExerciseQuery(text: text), in: library.candidates, history: history,
                                                        preferences: preferences, includeAvoided: false) {
                    ranked = (text, ids)
                }
            }
            .navigationTitle("Swap exercise")
            .diagnosticsScreen("Swap exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { EddyCancelItem { dismiss() } }
            .task {
                history = ExerciseFilter.historyCounts(in: context)
                preferences = ExerciseSettingsStore.preferences(in: context)
                let service = SubstitutesService(api: app.isUITesting ? nil : app.api, context: context)
                items = await service.substitutes(for: exerciseId, profileId: profileId).items
                loading = false
            }
        }
    }

    private func row(id: String, name: String, media: [MediaItem]) -> some View {
        Button {
            onPick(id)
            dismiss()
        } label: {
            EddyRow(name, leading: ExerciseThumbnailView(url: ExerciseThumbnail.url(for: media), size: 36))
        }
        .accessibilityIdentifier("swap-\(id)")
    }
}

/// Shown after Finish.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let formatter: UnitFormatter
    /// The finished workout. Its PRs (M2 rules: every record kind, measured against earlier history) are listed.
    var workoutId: UUID?
    /// Called with the "How did it go?" note when Done is tapped.
    var onNotes: (String) -> Void = { _ in }
    let onDone: () -> Void
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            List {
                EddyListSection("Workout") {
                    LabeledContent("Duration", value: TimeText.duration(summary.durationS))
                    LabeledContent("Exercises", value: "\(summary.exerciseCount)")
                    HStack {
                        Text("Sets")
                        Spacer()
                        Text("\(summary.completedSets)").eddyText(.data).accessibilityIdentifier("summarySets")
                    }
                    LabeledContent("Volume", value: formatter.format(kg: summary.volumeKg))
                }
                EddyListSection("How did it go?") {
                    TextField("Add a note", text: $notes, axis: .vertical)
                        .accessibilityIdentifier("summaryNotes")
                }
                if let workoutId {
                    WorkoutPRSection(workoutId: workoutId)
                }
            }
            .eddyList()
            .navigationTitle("Workout complete")
            .diagnosticsScreen("Workout complete")
            .toolbar {
                EddyConfirmItem("Done", identifier: "summaryDone") {
                    onNotes(notes)
                    onDone()
                }
            }
        }
    }
}
