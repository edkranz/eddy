import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var editing = false
    @State private var progress: ExerciseProgressState?

    var body: some View {
        List {
            if !exercise.media.isEmpty {
                EddyListSection {
                    ExerciseMediaView(items: exercise.media)
                }
            }
            if !exercise.instructions.isEmpty {
                EddyListSection("Instructions") {
                    ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top) {
                            Text("\(i + 1).").foregroundStyle(.ink2)
                            Text(step)
                        }
                    }
                }
            }
            if let progress, !progress.result.bestSets.isEmpty {
                ExerciseProgressChartSection(state: progress)
                EddyListSection {
                    NavigationLink {
                        ExerciseProgressView(exerciseId: exercise.id)
                    } label: {
                        Label("Records", systemImage: "trophy")
                    }
                }
            }
            EddyListSection {
                LabeledContent("Category", value: exercise.categoryKind.title)
                LabeledContent("Equipment", value: EquipmentCatalog.describe(exercise.equipment))
                LabeledContent("Tracking", value: exercise.tracking.title)
                if let level = exercise.level { LabeledContent("Level", value: level.capitalized) }
                if let bw = exercise.bwFactor { LabeledContent("Bodyweight factor", value: UnitFormatter.trim(bw, maxFractionDigits: 2)) }
            }
            EddyListSection("Muscles") {
                ForEach(exercise.muscles, id: \.muscleId) { m in
                    LabeledContent(muscles.first { $0.id == m.muscleId }?.name ?? m.muscleId, value: m.role.rawValue.capitalized)
                }
            }
            if exercise.isCustom {
                EddyListSection {
                    Button("Delete exercise", role: .destructive) {
                        exercise.markDeleted()
                        try? context.save()
                        dismiss()
                    }
                    .foregroundStyle(.ink)
                }
            }
        }
        .eddyList()
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if exercise.isCustom {
                ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true }.eddyBarKey() }
                    .eddyBarKeys()
            }
        }
        .sheet(isPresented: $editing) { ExerciseEditorView(exercise: exercise, initialName: "") { _ in } }
        .task(id: exercise.id) {
            progress = try? ExerciseProgressLoader.load(exerciseId: exercise.id, store: HistoryStore(context: context))
        }
    }
}

/// The exercise page by id, for cards in plans, routines and the live workout.
struct ExercisePageView: View {
    let exerciseId: String
    @Environment(\.modelContext) private var context

    var body: some View {
        if let exercise = try? Exercise.find(id: exerciseId, in: context) {
            ExerciseDetailView(exercise: exercise)
        } else {
            EddyEmptyState(title: "Exercise not found", systemImage: "questionmark.circle")
                .eddyScreen()
        }
    }
}

/// The exercise page as a sheet, so the live workout stays underneath.
struct ExercisePageSheet: View {
    let exerciseId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ExercisePageView(exerciseId: exerciseId)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.eddyBarKey(.primary) }.eddyBarKeys()
                }
        }
    }
}

/// An exercise card's header: a small demo thumbnail and the name.
struct ExerciseCardHeader: View {
    let name: String
    let thumbnail: URL?

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumbnailView(url: thumbnail)
            Text(name)
                .eddyText(.headline)
                .foregroundStyle(.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
