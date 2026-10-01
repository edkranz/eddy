import SwiftData
import SwiftUI

/// M1 placeholder for Today: start a workout and see recent ones. Planned workouts arrive in M4.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Query(TodayView.recent) private var recent: [Workout]

    static var recent: FetchDescriptor<Workout> {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        return d
    }

    var body: some View {
        NavigationStack {
            List {
                Section { MiniHeatmapCard() }
                Section {
                    Button {
                        app.startEmptyWorkout()
                    } label: {
                        Label("Start empty workout", systemImage: "plus.circle.fill").font(.headline)
                    }
                    .accessibilityIdentifier("startEmptyWorkout")
                } footer: {
                    Text("Today's planned workout will appear here once Claude is connected.")
                }
                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("No workouts yet").foregroundStyle(.secondary)
                    }
                    ForEach(recent) { w in
                        NavigationLink(value: w.id) { WorkoutRow(workout: w) }
                    }
                }
                if let error = app.lastSyncError {
                    Section { Text("Sync: \(error)").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Today")
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
            .toolbar { SettingsToolbarButton() }
            .refreshable { await app.syncNow() }
        }
    }
}
