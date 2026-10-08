import Foundation
import SwiftData

/// Deterministic fixtures for the `-eddy-ui-testing` launch mode (in-memory store, no network).
enum UITestSeeder {
    static let userId = UUID(uuidString: "0192a000-0000-7000-8000-000000000001")!
    static let benchId = "ui-bench-press"
    static let routineName = "Push Day"
    /// Settings › Agent › Coach notes (`preferences.coach_notes`), as the agent writes them.
    static let coachNotes = """
        Intermediate lifter, 4 days a week. Trains **mornings before work**; sessions cap at *60 minutes*.

        ## Athlete profile
        - Bench 1RM ~95 kg (tested Sep 2026)
        - Goal: **front lever** by March
          - Tuck → advanced tuck first
          - Hold 3 × 10 s before progressing
        - Prefers barbell compounds over machines

        ## Standing decisions
        1. Deload every 5th week, or when the engine flags it
        2. Keep pressing volume at **12–16** hard sets a week
        3. No overhead pressing while the left shoulder is sore

        > Left shoulder twinged on 2026-09-28. Check in before any overhead work.

        ### Next review
        Re-test bench after the deload. Swap `incline DB` for dips if the shoulder stays quiet.
        """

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
        let settings = UserSettings(id: userId, defaultRestS: 90, updatedAt: .now.addingTimeInterval(-2 * 86_400))
        settings.preferences = (try? JSONEncoder().encode(JSONValue.object([
            CoachNotes.preferenceKey: .string(coachNotes), "days_per_week": .number(4),
        ]))) ?? settings.preferences
        context.insert(settings)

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
    /// Chest is still recovering after the seeded workout; triceps is ready. `demo` (screenshots)
    /// gives every muscle a state, spread across the colour ramp.
    nonisolated static func trainingStateJSON(now: Date = .now, demo: Bool = false) -> Data {
        if demo { return demoTrainingStateJSON(now: now) }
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

    /// (muscle, recovery %, hours until ready, hard sets this week): a push day yesterday, legs two days ago.
    private nonisolated static let demoMuscles: [(String, Double, Double?, Double)] = [
        ("chest", 58, 20, 7), ("front_delts", 66, 14, 6), ("side_delts", 81, 6, 9), ("rear_delts", 94, nil, 12),
        ("serratus", 88, 2, 4), ("lats", 92, nil, 14), ("upper_back", 90, nil, 12), ("traps", 85, 3, 10),
        ("lower_back", 77, 9, 6), ("neck", 100, nil, 0), ("biceps", 95, nil, 11), ("triceps", 62, 18, 8),
        ("forearms", 89, 1, 8), ("abs", 73, 10, 6), ("obliques", 84, 4, 5), ("hip_flexors", 79, 7, 3),
        ("glutes", 69, 16, 9), ("quads", 52, 30, 10), ("hamstrings", 71, 12, 8), ("adductors", 86, 3, 5),
        ("abductors", 91, nil, 6), ("calves", 97, nil, 21),
    ]

    private nonisolated static func demoTrainingStateJSON(now: Date) -> Data {
        let muscles = demoMuscles.map { id, pct, hours, sets in
            let ready = hours.map { "\"\(ISO8601.string(from: now.addingTimeInterval($0 * 3_600)))\"" } ?? "null"
            return """
                { "id": "\(id)", "recovery_pct": \(pct), "ready_at": \(ready), "weekly_hard_sets": \(sets),
                  "target_min": 10, "target_max": 20 }
                """
        }
        let json = """
        {
          "as_of": "\(ISO8601.string(from: now))", "params_version": 1,
          "muscles": [\(muscles.joined(separator: ",\n"))],
          "exercises_next": [], "skills": [], "activities_7d": null, "protein": null, "gtg": [],
          "equipment_profile_today": null
        }
        """
        return Data(json.utf8)
    }
}
