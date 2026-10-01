import SwiftData
import SwiftUI

/// Keeps GTG notifications in step with programs, open workouts and the app lifecycle.
/// Triggers: launch and sign-in, app open, any program change (editor saves and rows pulled by sync, e.g. created by
/// Claude over MCP), a workout starting or finishing (start: suppress until local midnight; finish: restore).
struct GTGLifecycleModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<GTGProgram> { $0.deletedAt == nil }) private var programs: [GTGProgram]
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil && $0.deletedAt == nil }) private var openWorkouts: [Workout]

    func body(content: Content) -> some View {
        content
            .task(id: app.auth.userId) {
                guard !app.isUITesting else { return }
                await app.gtg.registerCategory()
                await app.gtg.reschedule(requestPermissionIfNeeded: true)
            }
            .onChange(of: scenePhase) { _, phase in
                guard !app.isUITesting, phase == .active else { return }
                Task { await app.gtg.reschedule(requestPermissionIfNeeded: true) }
            }
            .onChange(of: programs.map(\.scheduleSignature)) {
                guard !app.isUITesting else { return }
                Task { await app.gtg.reschedule(requestPermissionIfNeeded: scenePhase == .active) }
            }
            .onChange(of: openWorkouts.map(\.id)) { oldIDs, newIDs in
                // Finish → apply is_max_test sets to GTG programs (the user confirms the reps on Today or the
                // GTG screen), then restore prompts; start → suppress them for the rest of the local day.
                var maxChanged = false
                for finished in Set(oldIDs).subtracting(newIDs) {
                    if let updates = try? GTGMaxTests.applyWorkoutMaxTests(workoutId: finished, in: context),
                       !updates.isEmpty {
                        maxChanged = true
                    }
                }
                guard !app.isUITesting else { return }
                Task {
                    await app.gtg.reschedule()
                    if maxChanged { app.requestSync() }
                }
            }
    }
}
