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
            Form {
                Section {
                    LabeledContent("Target (\(formatter.weightUnit))") {
                        WeightField(label: formatter.weightUnit, kg: $targetKg, formatter: formatter)
                            .accessibilityIdentifier("plateTarget")
                    }
                    LabeledContent("Bar", value: formatter.format(kg: bar))
                }
                if let targetKg {
                    let load = PlateCalculator.load(targetKg: targetKg, barKg: bar, plates: plates)
                    Section("Each side") {
                        if load.perSide.isEmpty {
                            Text("Empty bar").foregroundStyle(.secondary)
                        } else {
                            Text(load.perSide.map { UnitFormatter.trim(formatter.displayWeight($0), maxFractionDigits: 2) }
                                .joined(separator: " + "))
                                .font(.title3.monospacedDigit())
                                .accessibilityIdentifier("platesPerSide")
                        }
                        LabeledContent("Total", value: formatter.format(kg: load.totalKg))
                        if !load.isExact {
                            Text(load.remainderKg > 0
                                 ? "\(formatter.format(kg: load.remainderKg)) short: not loadable with your plates."
                                 : "Target is below the bar.")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("Plate calculator")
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
        let firstWorking = session.sets(for: wex).first { $0.setType != .warmup && $0.weightKg != nil }?.weightKg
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
            Form {
                LabeledContent("Working weight (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $workingKg, formatter: formatter)
                }
                Section("Warm-up") {
                    if warmups.isEmpty { Text("Enter a working weight").foregroundStyle(.secondary) }
                    ForEach(Array(warmups.enumerated()), id: \.offset) { _, w in
                        Text("\(formatter.format(kg: w.weightKg)) × \(w.reps)")
                    }
                }
            }
            .navigationTitle("Warm-up sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        try? session.insertWarmups(warmups, into: wex)
                        dismiss()
                    }
                    .disabled(warmups.isEmpty)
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

    var body: some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let matching = ExerciseFilter.apply(ExerciseQuery(text: search), to: exercises, history: history)
        let byId = Dictionary(matching.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = SwapList.make(suggested: items, matching: matching.map(\.id), current: exerciseId, searching: searching)
        NavigationStack {
            List {
                if loading || !list.suggested.isEmpty {
                    Section("Suggested") {
                        if loading { ProgressView().frame(maxWidth: .infinity) }
                        ForEach(list.suggested, id: \.exerciseId) { s in
                            row(id: s.exerciseId, name: s.name, media: byId[s.exerciseId]?.media
                                ?? (try? Exercise.find(id: s.exerciseId, in: context))?.media ?? [])
                        }
                    }
                }
                Section(searching ? "Results" : "All exercises") {
                    ForEach(list.library, id: \.self) { id in
                        if let e = byId[id] { row(id: e.id, name: e.name, media: e.media) }
                    }
                    if list.library.isEmpty && list.suggested.isEmpty && !loading {
                        Text("No matches").foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
            .navigationTitle("Swap exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                history = ExerciseFilter.historyCounts(in: context)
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
            HStack(spacing: 12) {
                ExerciseThumbnailView(url: ExerciseThumbnail.url(for: media), size: 36)
                Text(name).foregroundStyle(.primary)
            }
        }
        .tint(.primary)
        .accessibilityIdentifier("swap-\(id)")
    }
}

/// Shown after Finish.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let formatter: UnitFormatter
    /// The finished workout. Its PRs (M2 rules: every record kind, measured against earlier history) are listed.
    var workoutId: UUID?
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Duration", value: UnitFormatter.duration(summary.durationS))
                    LabeledContent("Exercises", value: "\(summary.exerciseCount)")
                    HStack {
                        Text("Sets")
                        Spacer()
                        Text("\(summary.completedSets)").foregroundStyle(.secondary).accessibilityIdentifier("summarySets")
                    }
                    LabeledContent("Volume", value: formatter.format(kg: summary.volumeKg))
                }
                if let workoutId {
                    WorkoutPRSection(workoutId: workoutId)
                }
            }
            .navigationTitle("Workout complete")
            .toolbar {
                Button("Done", action: onDone).bold().accessibilityIdentifier("summaryDone")
            }
        }
    }
}
