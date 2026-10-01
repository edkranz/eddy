import Foundation
import SwiftData

/// Deterministic fixtures for the `-eddy-ui-testing` launch mode (in-memory store, no network).
enum UITestSeeder {
    static let userId = UUID(uuidString: "0192a000-0000-7000-8000-000000000001")!
    static let benchId = "ui-bench-press"
    static let routineName = "Push Day"

    @MainActor
    static func seed(_ context: ModelContext) throws {
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        context.insert(Muscle(id: "triceps", name: "Triceps", region: "arms"))
        context.insert(Exercise(id: benchId, name: "Bench Press (UI Test)", source: "curated",
                                equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [ExerciseMuscle(muscleId: "chest", role: .primary),
                                          ExerciseMuscle(muscleId: "triceps", role: .secondary)]))
        context.insert(Exercise(id: "ui-push-up", name: "Push-up (UI Test)", source: "curated",
                                trackingType: .bodyweightReps, bwFactor: 0.64,
                                muscles: [ExerciseMuscle(muscleId: "chest", role: .primary)]))
        context.insert(UserSettings(id: userId, defaultRestS: 90))

        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: benchId, restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 8, repsMax: 10, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 8, repsMax: 10, rirTarget: 2),
            ]),
        ])])
        context.insert(Routine(name: routineName, doc: doc, needsSync: false))

        // A finished workout two days ago so "previous" shows 60 kg × 8.
        let start = Date.now.addingTimeInterval(-2 * 86_400)
        let past = Workout(name: "Old Push", startedAt: start, endedAt: start.addingTimeInterval(3_600), needsSync: false)
        context.insert(past)
        let wex = WorkoutExercise(workoutId: past.id, exerciseId: benchId, sort: 0, needsSync: false)
        context.insert(wex)
        for i in 0..<2 {
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, weightKg: 60, reps: 8, rir: 2,
                                      completedAt: start.addingTimeInterval(Double(600 * (i + 1))), needsSync: false))
        }
        try context.save()
    }

    /// GET /v1/training-state stand-in for UI-test mode, so the heatmap never calls the network.
    /// Chest is still recovering after the seeded workout; triceps is ready.
    nonisolated static func trainingStateJSON(now: Date = .now) -> Data {
        let asOf = ISO8601.string(from: now)
        let chestReady = ISO8601.string(from: now.addingTimeInterval(20 * 3_600))
        let json = """
        {
          "as_of": "\(asOf)", "params_version": 1,
          "muscles": [
            { "id": "chest", "recovery_pct": 62, "ready_at": "\(chestReady)", "weekly_hard_sets": 2,
              "target_min": 10, "target_max": 20 },
            { "id": "triceps", "recovery_pct": 94, "ready_at": null, "weekly_hard_sets": 1,
              "target_min": 10, "target_max": 20 }
          ],
          "exercises_next": [], "skills": [], "activities_7d": null, "protein": null, "gtg": [],
          "equipment_profile_today": null
        }
        """
        return Data(json.utf8)
    }
}
