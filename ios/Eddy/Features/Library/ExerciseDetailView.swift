import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var editing = false

    var body: some View {
        List {
            if !exercise.media.isEmpty {
                Section {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(exercise.media.filter { $0.kind != .video }, id: \.url) { item in
                                AsyncImage(url: URL(string: item.url)) { image in
                                    image.resizable().scaledToFit()
                                } placeholder: {
                                    ProgressView()
                                }
                                .frame(width: 240, height: 180)
                                .clipShape(.rect(cornerRadius: 8))
                            }
                        }
                    }
                    if let credit = exercise.media.compactMap(\.credit).first {
                        Text(credit).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                LabeledContent("Category", value: exercise.categoryKind.title)
                LabeledContent("Equipment", value: EquipmentCatalog.describe(exercise.equipment))
                LabeledContent("Tracking", value: exercise.tracking.title)
                if let level = exercise.level { LabeledContent("Level", value: level.capitalized) }
                if let bw = exercise.bwFactor { LabeledContent("Bodyweight factor", value: UnitFormatter.trim(bw, maxFractionDigits: 2)) }
            }
            Section("Muscles") {
                ForEach(exercise.muscles, id: \.muscleId) { m in
                    LabeledContent(muscles.first { $0.id == m.muscleId }?.name ?? m.muscleId, value: m.role.rawValue.capitalized)
                }
            }
            if !exercise.instructions.isEmpty {
                Section("Instructions") {
                    ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top) {
                            Text("\(i + 1).").foregroundStyle(.secondary)
                            Text(step)
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    ExerciseProgressView(exerciseId: exercise.id)
                } label: {
                    Label("Progress & PRs", systemImage: "chart.line.uptrend.xyaxis")
                }
            }
            if exercise.isCustom {
                Section {
                    Button("Delete exercise", role: .destructive) {
                        exercise.markDeleted()
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(exercise.name)
        .toolbar {
            if exercise.isCustom { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) { ExerciseEditorView(exercise: exercise, initialName: "") { _ in } }
    }
}
