import SwiftData
import SwiftUI

/// Searchable, filterable list of exercises. Used as the library screen and as a picker.
struct ExerciseListContent: View {
    let onSelect: ((Exercise) -> Void)?
    /// A picker that is not choosing an exercise for a workout (the Hevy import maps past history) still lists avoided ones.
    var includesAvoided = false
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name)
    private var exercises: [Exercise]
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @Environment(\.modelContext) private var context
    /// The avoid / prefer markers (`user_exercise_settings`): live, so the library follows an edit made on the page.
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil }) private var settingsRows: [ExerciseSettings]
    @State private var query = ExerciseQuery()
    @State private var creating = false
    /// Exercise id → times logged; search ranks the user's own exercises higher.
    @State private var history: [String: Int] = [:]
    /// The library as values, rebuilt by `ExerciseLibraryIndex` only when the rows change, not per keystroke.
    @State private var library = ExerciseLibrarySnapshot()
    /// The last ranked search and the query it answers; ranking runs off the main actor after a short pause in typing.
    @State private var ranked: (query: ExerciseQuery, ids: [String])?

    /// The ids to list: the newest ranking while the next one runs; without text (or before the first ranking) the
    /// filtered library, which is cheap and needs no pause.
    /// The library (browse and search) lists avoided exercises, marked; a picker, where the athlete chooses an exercise
    /// for a workout, leaves them out.
    private var includeAvoided: Bool { Self.listsAvoided(picking: onSelect != nil, includesAvoided: includesAvoided) }

    /// The library lists avoided exercises; a picker leaves them out unless it asked to keep them.
    static func listsAvoided(picking: Bool, includesAvoided: Bool) -> Bool { !picking || includesAvoided }

    private func resultIds(_ library: ExerciseLibrarySnapshot, preferences: [String: ExercisePreference]) -> [String] {
        if !ExerciseSearch.tokens(query.text).isEmpty, let ranked, ranked.query.muscle == query.muscle,
           ranked.query.equipment == query.equipment, ranked.query.category == query.category { return ranked.ids }
        return ExerciseFilter.results(ExerciseQuery(muscle: query.muscle, equipment: query.equipment, category: query.category),
                                      in: library.candidates, preferences: preferences,
                                      includeAvoided: includeAvoided)
    }

    var body: some View {
        let shown = library.orBuilt(from: exercises)
        let preferences = ExerciseSettingsStore.preferences(from: settingsRows)
        let results = resultIds(shown, preferences: preferences).compactMap { shown.byId[$0] }
        List {
            EddyListSection {
                filterBar
            }
            EddyListSection("\(results.count) exercises") {
                ForEach(results) { e in
                    if let onSelect {
                        Button { onSelect(e) } label: { ExerciseRow(exercise: e, preference: preferences[e.id]) }
                            .accessibilityIdentifier("pick-\(e.id)")
                    } else {
                        NavigationLink { ExerciseDetailView(exercise: e) } label: { ExerciseRow(exercise: e, preference: preferences[e.id]) }
                    }
                }
            }
        }
        .eddyList()
        .searchable(text: $query.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .background { ExerciseLibraryIndex(library: $library) }
        .task { history = ExerciseFilter.historyCounts(in: context) }
        .task(id: ExerciseRanking.Key(query: query, generation: library.generation, historyCount: history.count,
                                      preferences: preferences)) {
            if ExerciseSearch.tokens(query.text).isEmpty { ranked = nil; return }
            let q = query
            if let ids = await ExerciseRanking.rank(q, in: library.candidates, history: history, preferences: preferences,
                                                    includeAvoided: includeAvoided) {
                ranked = (q, ids)
            }
        }
        .toolbar {
            EddyBarItem("New custom exercise", systemImage: "plus") { creating = true }
        }
        .eddySheet(isPresented: $creating) {
            ExerciseEditorView(exercise: nil, initialName: query.text) { created in onSelect?(created) }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("Any muscle") { query.muscle = nil }
                    ForEach(muscles) { m in Button(m.name) { query.muscle = m.id } }
                } label: { chip(query.muscle.flatMap { id in muscles.first { $0.id == id }?.name } ?? "Muscle", isSet: query.muscle != nil) }
                Menu {
                    Button("Any equipment") { query.equipment = nil }
                    Button("Bodyweight") { query.equipment = EquipmentCatalog.bodyweightFilter }
                    ForEach(EquipmentCatalog.all, id: \.self) { e in Button(EquipmentCatalog.title(e)) { query.equipment = e } }
                } label: { chip(query.equipment.map(EquipmentCatalog.title) ?? "Equipment", isSet: query.equipment != nil) }
                Menu {
                    Button("Any category") { query.category = nil }
                    ForEach(ExerciseCategory.allCases, id: \.self) { c in Button(c.title) { query.category = c } }
                } label: { chip(query.category?.title ?? "Category", isSet: query.category != nil) }
                if query != ExerciseQuery(text: query.text) {
                    Button("Clear") { query = ExerciseQuery(text: query.text) }.buttonStyle(EddyChipStyle())
                }
            }
        }
    }

    /// A filter chip: a chip key (inverse while the filter is set).
    private func chip(_ title: String, isSet: Bool = false) -> some View {
        EddyChipBody(label: Text(title), isSelected: isSet)
    }
}

struct ExerciseRow: View {
    let exercise: Exercise
    /// The athlete's marker for this exercise: "Avoid" outlined, "Prefer" inverse.
    var preference: ExercisePreference?
    var body: some View {
        EddyRow(exercise.name,
                subtitle: "\(exercise.primaryMuscleIds.joined(separator: ", ")) · \(EquipmentCatalog.describe(exercise.equipment))") {
            HStack(spacing: 6) {
                if exercise.isCustom { EddyStatusTag(text: "Custom", outlined: true) }
                switch preference {
                case .avoid: EddyStatusTag(text: "Avoid", outlined: true)
                case .prefer: EddyStatusTag(text: "Prefer")
                case nil: EmptyView()
                }
            }
        }
    }
}

struct ExerciseLibraryView: View {
    var body: some View {
        ExerciseListContent(onSelect: nil)
            .navigationTitle("Exercises")
            .diagnosticsScreen("Exercises")
    }
}

/// Modal picker that returns one exercise and dismisses.
struct ExercisePickerView: View {
    /// True only where the pick is not for a workout (the Hevy import's mapping of past history).
    var includesAvoided = false
    let onPick: (Exercise) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ExerciseListContent(onSelect: { e in
                onPick(e)
                dismiss()
            }, includesAvoided: includesAvoided)
            .navigationTitle("Add exercise")
            .diagnosticsScreen("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { EddyCancelItem { dismiss() } }
        }
    }
}
