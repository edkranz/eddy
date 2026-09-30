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
}
