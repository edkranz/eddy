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
    @State private var search = ""

    private var suggested: [Exercise] {
        GTGExerciseNames.suggestedIDs.compactMap { id in exercises.first { $0.id == id } }
    }

    private var filtered: [Exercise] {
        guard !search.isEmpty else { return exercises }
        return exercises.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            if search.isEmpty, !suggested.isEmpty {
                Section("Suggested") {
                    ForEach(suggested, id: \.id) { row($0) }
                }
            }
            Section(search.isEmpty ? "All exercises" : "Results") {
                ForEach(filtered, id: \.id) { row($0) }
            }
        }
        .searchable(text: $search, prompt: "Search exercises")
        .navigationTitle("Exercise")
    }

    private func row(_ exercise: Exercise) -> some View {
        Button {
            selection = exercise.id
            dismiss()
        } label: {
            HStack {
                Text(exercise.name)
                Spacer()
                if selection == exercise.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .foregroundStyle(.primary)
    }
}
