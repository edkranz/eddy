import SwiftData
import SwiftUI

/// M1: a simple list of finished workouts. Calendar, charts and PRs arrive in M2.
struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.deletedAt == nil },
           sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]

    var body: some View {
        NavigationStack {
            List(workouts) { w in
                NavigationLink(value: w.id) { WorkoutRow(workout: w) }
            }
            .overlay {
                if workouts.isEmpty {
                    ContentUnavailableView("No workouts", systemImage: "clock",
                                           description: Text("Finished workouts and Hevy imports show up here."))
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
        }
    }
}

/// Read-only view of a finished workout, with delete.
struct WorkoutDetailView: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let workout = try? Workout.find(id: workoutId, in: context)
        let exercises = (try? WorkoutExercise.forWorkout(workoutId, in: context)) ?? []
        List {
            if let workout {
                Section {
                    WorkoutRow(workout: workout)
                    if let notes = workout.notes { Text(notes) }
                }
            }
            ForEach(exercises) { wex in
                let ex = try? Exercise.find(id: wex.exerciseId, in: context)
                Section(ex?.name ?? wex.exerciseId) {
                    ForEach(Array(((try? WorkoutSet.forExercise(wex.id, in: context)) ?? []).enumerated()), id: \.element.id) { i, s in
                        HStack {
                            Text(s.setType == .normal ? "\(i + 1)" : s.setType.shortLabel)
                                .frame(width: 24).foregroundStyle(.secondary)
                            Text(PreviousPerformance.describe(SetSnapshot(s), tracking: ex?.tracking ?? .weightReps,
                                                              formatter: app.formatter))
                        }
                    }
                }
            }
            Section {
                Button("Delete workout", role: .destructive) {
                    deleteWorkout(exercises: exercises)
                    dismiss()
                }
            }
        }
        .navigationTitle(workout?.name ?? "Workout")
    }

    private func deleteWorkout(exercises: [WorkoutExercise]) {
        guard let workout = try? Workout.find(id: workoutId, in: context) else { return }
        let now = Date.now
        for wex in exercises {
            for s in (try? WorkoutSet.forExercise(wex.id, in: context)) ?? [] { s.markDeleted(at: now) }
            wex.markDeleted(at: now)
        }
        workout.markDeleted(at: now)
        try? context.save()
        Task { await app.syncNow() }
    }
}
