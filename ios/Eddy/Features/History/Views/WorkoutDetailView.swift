import SwiftData
import SwiftUI

struct WorkoutDetailView: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @State private var detail: WorkoutDetail?
    @State private var loaded = false
    @State private var editing = false
    @State private var confirmingDelete = false
    /// Why the last "Leave out of trends" did not save.
    @State private var excludeError: String?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let detail {
                EddyListSection {
                    LabeledContent("Started", value: detail.startedAt.eddyDateTime(in: app.timeZone))
                    if let ended = detail.endedAt {
                        LabeledContent("Duration", value: TimeText.duration(ended.timeIntervalSince(detail.startedAt)))
                    }
                    if let notes = detail.notes, !notes.isEmpty { Text(notes) }
                }
                ForEach(detail.blocks) { block in
                    EddyListSection(block.exerciseName, content: {
                        ForEach(block.lines) { line in
                            Text(line.text).font(.eddy(.body))
                        }
                        if block.excludeFromTrends {
                            Text("Not in trends").font(.eddy(.caption)).foregroundStyle(.ink2)
                        }
                        if let notes = block.notes, !notes.isEmpty {
                            Text(notes).font(.eddy(.caption)).foregroundStyle(.ink2)
                        }
                        NavigationLink("View progress") { ExerciseProgressView(exerciseId: block.exerciseId) }
                    }, trailing: {
                        EddyMoreMenu("\(block.exerciseName) options") {
                            Button(block.excludeFromTrends ? "Include in trends" : "Leave out of trends",
                                   systemImage: block.excludeFromTrends ? "chart.line.uptrend.xyaxis" : "eye.slash") {
                                setExcluded(!block.excludeFromTrends, workoutExerciseId: block.id)
                            }
                        }
                    })
                }
            }
        }
        .eddyList()
        .overlay {
            if detail == nil && loaded {
                EddyEmptyState(title: "Workout not found", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(detail?.name ?? "Workout")
        .diagnosticsScreen("Workout detail")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil {
                EddyBarMenu {
                    Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete workout", systemImage: "trash") }.eddyMenuTint()
                }
            }
        }
        .eddySheet(isPresented: $editing, onDismiss: reload) {
            WorkoutEditView(workoutId: workoutId) { app.requestSync() }
        }
        .eddyErrorAlert("Couldn't change trends", message: $excludeError)
        .confirmationDialog("Delete this workout?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) { deleteWorkout() }
        } message: {
            Text("Removed from history, PRs and exports on all devices.")
        }
        .task { reload() }
    }

    private func setExcluded(_ excluded: Bool, workoutExerciseId: UUID) {
        do {
            try WorkoutEditor.setExcludedFromTrends(excluded, workoutExerciseId: workoutExerciseId, workoutId: workoutId, in: context)
            app.requestSync()
        } catch {
            excludeError = (error as? WorkoutEditError)?.message ?? "The change wasn't saved. Try again."
        }
        reload()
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
