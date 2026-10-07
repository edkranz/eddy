import Foundation
import SwiftData

/// Extra fixtures for `-eddy-demo-data` (UI tests and screenshots only): the bundled reference, a few months of
/// workouts, today's plan, food, body weight and a run, so every screen has something to show.
extension UITestSeeder {
    static let demoArgument = "-eddy-demo-data"
    /// With `-eddy-demo-data`: the GTG program's whole target for today is logged, so the Today card is done for the day.
    static let gtgDoneArgument = "-eddy-demo-gtg-done"

    @MainActor
    static func seedDemo(_ context: ModelContext, reference: ReferenceLoader, now: Date = .now) throws {
        _ = try? reference.loadBundledIfNeeded()
        let day: TimeInterval = 86_400

        // Workouts every few days over the last four months (not in the last three days: the
        // live-workout UI test expects the seeded "Old Push" to be the latest bench session).
        for (i, offset) in stride(from: 4, through: 120, by: 3).enumerated() {
            let start = now.addingTimeInterval(-Double(offset) * day)
            let w = Workout(name: i.isMultiple(of: 2) ? "Upper" : "Lower", startedAt: start,
                            endedAt: start.addingTimeInterval(3_000), needsSync: false)
            context.insert(w)
            let wex = WorkoutExercise(workoutId: w.id, exerciseId: benchId, sort: 0, needsSync: false)
            context.insert(wex)
            for s in 0..<3 {
                context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: s, weightKg: 50 + Double(i % 5) * 2.5,
                                          reps: 8, rir: 2, completedAt: start.addingTimeInterval(Double(300 * (s + 1))),
                                          needsSync: false))
            }
        }

        // Today's plan from Claude, with bundled exercises so the cards show demo thumbnails (still, GIF, YouTube).
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "barbell-bench-press-medium-grip", restS: 120, sets: [
                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 62.5, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 62.5, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 62.5, rirTarget: 2),
            ]),
            TemplateItem(exerciseId: "pushups", restS: 90, sets: [
                TemplateSet(type: .normal, repsMin: 12, repsMax: 15, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 12, repsMax: 15, rirTarget: 2),
            ]),
            TemplateItem(exerciseId: "band-shoulder-dislocate", restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 10, repsMax: 10),
            ]),
        ])])
        // A routine with a superset for the live-workout screenshots.
        context.insert(Routine(name: "Upper A", doc: TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: benchId, restS: 120, sets: [
                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 62.5, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 62.5, rirTarget: 2),
            ]),
            TemplateItem(exerciseId: "dumbbell-bicep-curl", superset: "A", restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 24, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 24, rirTarget: 2),
            ]),
            TemplateItem(exerciseId: "pushups", superset: "A", restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 12, repsMax: 15, rirTarget: 2),
            ]),
        ])]), needsSync: false))
        // A skill goal for Train → Skills.
        _ = try? SkillGoalActions.addGoal(skillId: "handstand", context: context, now: now)
        // Train → GTG: an active program with a few sets in the last hour and a half, and a paused one.
        let pullups = GTGProgram(exerciseId: "pullups", repsPerSet: 4, windowStart: "07:00", windowEnd: "21:00",
                                 intervalMin: 60, weekdays: Array(1...7), currentMax: 12, now: now - 7 * day)
        context.insert(pullups)
        let gtgDone = ProcessInfo.processInfo.arguments.contains(gtgDoneArgument)
        let target = GTGStats.dailyTarget(pullups.snapshot(exerciseName: "Pullups"), now: now, timeZone: .current)
        let minutesAgo: [Double] = gtgDone ? (1...max(1, target)).map { Double($0) } : [90, 60, 30]
        for minutes in minutesAgo {
            context.insert(GTGSet(programId: pullups.id, exerciseId: "pullups", reps: 4, status: .done,
                                  at: now - minutes * 60))
        }
        context.insert(GTGProgram(exerciseId: "pushups", repsPerSet: 10, active: false, now: now - 6 * day))
        let today = TodayPlanner.localDateString(now, timeZone: .current)
        context.insert(PlannedWorkout(date: today, name: "Push A", createdBy: "claude",
                                      rationale: "Chest is recovered and under its weekly target, so today leads with a heavy press.\n\nLegs are still recovering from Saturday's run: no squats or lunges.\nKeep the push-ups crisp and stop two reps short of failure.",
                                      docData: (try? JSONEncoder().encode(doc)) ?? Data()))

        // Food: today and the last week.
        context.insert(FoodLog(at: now.addingTimeInterval(-3 * 3_600), proteinG: 32, note: "Protein shake"))
        context.insert(FoodLog(at: now.addingTimeInterval(-6 * 3_600), grams: 200, proteinG: 46, note: "Chicken breast"))
        for d in 1...6 {
            context.insert(FoodLog(at: now.addingTimeInterval(-Double(d) * day), proteinG: Double(110 + d * 9), note: "Meals"))
        }
        context.insert(SavedMeal(name: "Brekky", items: [SavedMealItem(foodId: nil, name: "Eggs", grams: 150,
                                                                       proteinG: 19, kcal: nil)]))

        // Body weight and a run from Apple Health.
        for d in stride(from: 0, through: 56, by: 7) {
            context.insert(BodyMeasurement(kind: "weight", value: 82 - Double(d) / 28, unit: "kg",
                                           at: now.addingTimeInterval(-Double(d) * day)))
        }
        let runStart = now.addingTimeInterval(-1 * day)
        let run = ImportedActivity(hkUuid: "demo-run", type: "run", startedAt: runStart,
                                   endedAt: runStart.addingTimeInterval(45 * 60), distanceM: 8_200,
                                   hrAvg: 152, hrMax: 171, ascentM: 60, descentM: 60,
                                   meta: ActivityMeta(sourceBundleId: "com.apple.health.demo", sourceName: "Apple Watch",
                                                      deviceName: "Apple Watch", deviceModel: "Watch", productType: "Watch7,9").jsonValue)
        context.insert(run)
        // The Strava app's Health copy of the same run, which the server marks as a duplicate (v1.1 §2).
        let copy = ImportedActivity(hkUuid: "demo-run-strava", type: "run", startedAt: runStart.addingTimeInterval(20),
                                    endedAt: runStart.addingTimeInterval(45 * 60 + 10), distanceM: 8_150,
                                    meta: ActivityMeta(sourceBundleId: "com.strava.stravaride", sourceName: "Strava",
                                                       deviceName: nil, deviceModel: nil, productType: nil).jsonValue)
        copy.duplicateOf = run.id.wireString
        context.insert(copy)
        try context.save()
    }
}
