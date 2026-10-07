import SwiftData
import SwiftUI

/// Searchable, filterable list of exercises. Used as the library screen and as a picker.
struct ExerciseListContent: View {
    let onSelect: ((Exercise) -> Void)?
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name)
    private var exercises: [Exercise]
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @Environment(\.modelContext) private var context
    @State private var query = ExerciseQuery()
    @State private var creating = false
    /// Exercise id → times logged; search ranks the user's own exercises higher.
    @State private var history: [String: Int] = [:]
    /// The library as values, rebuilt only when the rows change (`libraryVersion`), not per keystroke.
    @State private var library = LibrarySnapshot()
    /// The last ranked search and the query it answers; ranking runs off the main actor after a short pause in typing.
    @State private var ranked: (query: ExerciseQuery, ids: [String])?

    /// Pause after a keystroke before ranking ~1,000 exercises.
    static let searchDebounce: Duration = .milliseconds(150)

    struct LibrarySnapshot {
        var candidates: [ExerciseFilter.Candidate] = []
        var byId: [String: Exercise] = [:]
    }

    static func snapshot(_ exercises: [Exercise]) -> LibrarySnapshot {
        LibrarySnapshot(candidates: ExerciseFilter.candidates(exercises),
                        byId: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Changes when a row is added, removed or edited (a reference refresh, a custom exercise).
    private var libraryVersion: [Date] {
        [Date(timeIntervalSince1970: Double(exercises.count)), exercises.lazy.map(\.updatedAt).max() ?? .distantPast]
    }

    /// The ids to list: the newest ranking while the next one runs; without text (or before the first ranking) the
    /// filtered library, which is cheap and needs no pause.
    private func resultIds(_ library: LibrarySnapshot) -> [String] {
        if !ExerciseSearch.tokens(query.text).isEmpty, let ranked, ranked.query.muscle == query.muscle,
           ranked.query.equipment == query.equipment, ranked.query.category == query.category { return ranked.ids }
        return ExerciseFilter.results(ExerciseQuery(muscle: query.muscle, equipment: query.equipment, category: query.category),
                                      in: library.candidates)
    }

    var body: some View {
        // Before the snapshot task's first run, build it for this one render.
        let shown = library.candidates.isEmpty && !exercises.isEmpty ? Self.snapshot(exercises) : library
        let results = resultIds(shown).compactMap { shown.byId[$0] }
        List {
            EddyListSection {
                filterBar
            }
            EddyListSection("\(results.count) exercises") {
                ForEach(results) { e in
                    if let onSelect {
                        Button { onSelect(e) } label: { ExerciseRow(exercise: e) }
                            .accessibilityIdentifier("pick-\(e.id)")
                    } else {
                        NavigationLink { ExerciseDetailView(exercise: e) } label: { ExerciseRow(exercise: e) }
                    }
                }
            }
        }
        .eddyList()
        .searchable(text: $query.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .task { history = ExerciseFilter.historyCounts(in: context) }
        .task(id: libraryVersion) {
            library = Self.snapshot(exercises)
            ranked = nil
        }
        .task(id: RankKey(query: query, libraryCount: library.candidates.count, historyCount: history.count)) {
            guard !ExerciseSearch.tokens(query.text).isEmpty else { ranked = nil; return }
            try? await Task.sleep(for: Self.searchDebounce)
            guard !Task.isCancelled else { return }
            let (q, candidates, history) = (query, library.candidates, history)
            let ids = await Task.detached(priority: .userInitiated) {
                ExerciseFilter.results(q, in: candidates, history: history)
            }.value
            guard !Task.isCancelled else { return }
            ranked = (q, ids)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }
                    .eddyBarKey()
                    .accessibilityLabel("New custom exercise")
            }
            .eddyBarKeys()
        }
        .sheet(isPresented: $creating) {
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
                    Button("Clear") { query = ExerciseQuery(text: query.text) }.font(.eddy(.body))
                }
            }
        }
    }

    /// A filter chip: a chip key (inverse while the filter is set).
    private func chip(_ title: String, isSet: Bool = false) -> some View {
        EddyChipBody(label: Text(title), isSelected: isSet)
    }
}

private struct RankKey: Equatable {
    let query: ExerciseQuery
    let libraryCount: Int
    let historyCount: Int
}

struct ExerciseRow: View {
    let exercise: Exercise
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(exercise.name).eddyText(.body, weight: .semibold)
                if exercise.isCustom { EddyStatusTag(text: "Custom", outlined: true) }
            }
            Text("\(exercise.primaryMuscleIds.joined(separator: ", ")) · \(EquipmentCatalog.describe(exercise.equipment))")
                .font(.eddy(.caption)).foregroundStyle(.ink2)
        }
    }
}

struct ExerciseLibraryView: View {
    var body: some View {
        ExerciseListContent(onSelect: nil)
            .navigationTitle("Exercises")
    }
}

/// Modal picker that returns one exercise and dismisses.
struct ExercisePickerView: View {
    let onPick: (Exercise) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ExerciseListContent { e in
                onPick(e)
                dismiss()
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys() }
        }
    }
}
