import SwiftData
import SwiftUI

enum GTGExerciseNames {
    static let suggestedIDs = ["pullups", "pushups", "chin-up"]

    static func name(for id: String, in context: ModelContext) -> String {
        var descriptor = FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first?.name) ?? id
    }
}

/// Any exercise can be used; pull-up and push-up variants are suggested first.
struct GTGExercisePicker: View {
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name) private var exercises: [Exercise]
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil }) private var settingsRows: [ExerciseSettings]
    @State private var search = ""

    /// The exercises to choose from: this picks an exercise for training, so avoided ones are left out.
    static func choices(_ exercises: [Exercise], search: String, preferences: [String: ExercisePreference]) -> [Exercise] {
        if search.isEmpty { return exercises.filter { preferences[$0.id] != .avoid } }
        return ExerciseFilter.apply(ExerciseQuery(text: search), to: exercises, preferences: preferences, includeAvoided: false)
    }

    static func suggested(_ exercises: [Exercise], preferences: [String: ExercisePreference]) -> [Exercise] {
        GTGExerciseNames.suggestedIDs.compactMap { id in exercises.first { $0.id == id && preferences[id] != .avoid } }
    }

    private var preferences: [String: ExercisePreference] { ExerciseSettingsStore.preferences(from: settingsRows) }
    private var suggested: [Exercise] { Self.suggested(exercises, preferences: preferences) }
    private var filtered: [Exercise] { Self.choices(exercises, search: search, preferences: preferences) }

    var body: some View {
        List {
            if search.isEmpty, !suggested.isEmpty {
                EddyListSection("Suggested") {
                    ForEach(suggested, id: \.id) { row($0) }
                }
            }
            EddyListSection(search.isEmpty ? "All exercises" : "Results") {
                ForEach(filtered, id: \.id) { row($0) }
            }
        }
        .eddyList()
        .searchable(text: $search, prompt: "Search exercises")
        .navigationTitle("Exercise")
    }

    private func row(_ exercise: Exercise) -> some View {
        EddySelectRow(exercise.name, isSelected: selection == exercise.id) {
            selection = exercise.id
            dismiss()
        }
    }
}
