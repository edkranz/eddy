import SwiftData
import SwiftUI

struct WorkoutDetailView: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @State private var detail: WorkoutDetail?
    @State private var loaded = false
    @State private var editing = false
    @State private var confirmingDelete = false
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let detail {
                EddyListSection {
                    LabeledContent("Started", value: detail.startedAt.formatted(date: .abbreviated, time: .shortened))
                    if let ended = detail.endedAt {
                        LabeledContent("Duration", value: Duration.seconds(ended.timeIntervalSince(detail.startedAt))
                            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                    }
                    if let notes = detail.notes, !notes.isEmpty { Text(notes) }
                }
                ForEach(detail.blocks) { block in
                    EddyListSection {
                        ForEach(block.lines) { line in
                            Text(line.text).font(.eddy(.body))
                        }
                        if let notes = block.notes, !notes.isEmpty {
                            Text(notes).font(.eddy(.caption)).foregroundStyle(.ink2)
                        }
                        NavigationLink {
                            ExerciseProgressView(exerciseId: block.exerciseId)
                        } label: {
                            Label("View progress", systemImage: "chart.line.uptrend.xyaxis")
                        }
                    } header: {
                        EddyListHeader(block.exerciseName)
                    }
                }
            } else if loaded {
                EddyEmptyState(title: "Workout not found", systemImage: "questionmark.circle")
                    .listRowBackground(Color.clear)
            }
        }
        .eddyList()
        .navigationTitle(detail?.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete workout", systemImage: "trash") }.eddyMenuTint()
                    } label: {
                        EddyBarKey { Image(systemName: "ellipsis") }
                    }
                    .accessibilityLabel("More")
                }
                .eddyBarKeys()
            }
        }
        .sheet(isPresented: $editing, onDismiss: reload) {
            WorkoutEditView(workoutId: workoutId) { app.requestSync() }.presentationBackground(.paper)
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) { deleteWorkout() }
        } message: {
            Text("Removed from history, PRs and exports on all devices.")
        }
        .task { reload() }
    }

    private func deleteWorkout() {
        do {
            try WorkoutEditor.delete(workoutId: workoutId, in: context)
            app.requestSync()
            dismiss()
        } catch {
            confirmingDelete = false
        }
    }

    private func reload() {
        detail = try? WorkoutDetailLoader.load(workoutId: workoutId, store: HistoryStore(context: context))
        loaded = true
    }
}
