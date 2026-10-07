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

    var body: some View {
        let results = ExerciseFilter.apply(query, to: exercises, history: history)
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
        .toolbar {
            Button { creating = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("New custom exercise")
        }
        .sheet(isPresented: $creating) {
            ExerciseEditorView(exercise: nil, initialName: query.text) { created in onSelect?(created) }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                Menu {
                    Button("Any muscle") { query.muscle = nil }
                    ForEach(muscles) { m in Button(m.name) { query.muscle = m.id } }
                } label: { chip(query.muscle.flatMap { id in muscles.first { $0.id == id }?.name } ?? "Muscle") }
                Menu {
                    Button("Any equipment") { query.equipment = nil }
                    Button("Bodyweight") { query.equipment = EquipmentCatalog.bodyweightFilter }
                    ForEach(EquipmentCatalog.all, id: \.self) { e in Button(EquipmentCatalog.title(e)) { query.equipment = e } }
                } label: { chip(query.equipment.map(EquipmentCatalog.title) ?? "Equipment") }
                Menu {
                    Button("Any category") { query.category = nil }
                    ForEach(ExerciseCategory.allCases, id: \.self) { c in Button(c.title) { query.category = c } }
                } label: { chip(query.category?.title ?? "Category") }
                if query != ExerciseQuery(text: query.text) {
                    Button("Clear") { query = ExerciseQuery(text: query.text) }.font(.eddy(.body))
                }
            }
        }
    }

    /// A filter chip: `label` text in a 1 pt hairline square.
    private func chip(_ title: String) -> some View {
        Text(title).eddyText(.label)
            .foregroundStyle(.ink)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .overlay { Rectangle().strokeBorder(.hairline, lineWidth: EddyStroke.frame) }
            .frame(minHeight: EddyLayout.minTap)
    }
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
