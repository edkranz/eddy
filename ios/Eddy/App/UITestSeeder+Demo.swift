import Foundation
import SwiftData

/// Extra fixtures for `-eddy-demo-data` (UI tests and screenshots only): the bundled reference, a few months of
/// workouts, today's plan, food, body weight and a run, so every screen has something to show.
extension UITestSeeder {
    static let demoArgument = "-eddy-demo-data"
    /// A custom loaded-carry exercise in the demo data (`-eddy-demo-data`).
    static let suitcaseCarryId = "ui-suitcase-carry"
    /// With `-eddy-demo-data`: the GTG program's whole target for today is logged, so the Today card is done for the day.
    static let gtgDoneArgument = "-eddy-demo-gtg-done"
    /// With `-eddy-demo-data`: the GTG program's window closed 10 minutes ago with 3 of its 5 sets in, so the Today
    /// card has no more prompts but is not done.
    static let gtgClosedArgument = "-eddy-demo-gtg-closed"

    /// With `-eddy-demo-data`: the bench press is opted into max-test reminders every 14 days and was never tested, so
    /// Today shows its "Max test due" row (#16 - Max test reminders).
    static let maxTestDueArgument = "-eddy-demo-max-test-due"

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
            if i == 0 {
                // Last time's carries (24 kg for 40 m in 30 s), so the Carry Day routine has a Previous column.
                let carry = WorkoutExercise(workoutId: w.id, exerciseId: suitcaseCarryId, sort: 1, needsSync: false)
                context.insert(carry)
                for s in 0..<2 {
                    context.insert(WorkoutSet(workoutExerciseId: carry.id, sort: s, weightKg: 24, durationS: 30,
                                              distanceM: 40, completedAt: start.addingTimeInterval(Double(1_800 + 120 * s)),
                                              needsSync: false))
                }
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
        // A loaded carry (a custom exercise with equipment) and a routine for it: the set rows get a kg field.
        context.insert(Exercise(id: suitcaseCarryId, name: "Suitcase Carry", source: "custom", equipment: ["kettlebell"],
                                trackingType: .distanceDuration))
        context.insert(Routine(name: "Carry Day", doc: TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: suitcaseCarryId, restS: 60, sets: [
                TemplateSet(type: .normal, durationS: 60, distanceM: 40),
                TemplateSet(type: .normal, durationS: 60, distanceM: 40),
            ]),
        ])]), needsSync: false))
        // A skill goal for Train → Skills.
        _ = try? SkillGoalActions.addGoal(skillId: "handstand", context: context, now: now)
        // Train → GTG: an active program with a few sets in the last hour and a half, and a paused one.
        let pullups = GTGProgram(exerciseId: "pullups", repsPerSet: 4, windowStart: "07:00", windowEnd: "21:00",
                                 intervalMin: 60, weekdays: Array(1...7), currentMax: 12, now: now - 7 * day)
        let gtgClosed = ProcessInfo.processInfo.arguments.contains(gtgClosedArgument)
        if gtgClosed {
            // 4 hours (5 prompts) ending 10 minutes ago (shorter just after midnight: a window never crosses it).
            let hhmm = { (date: Date) -> String in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            }
            pullups.windowStart = hhmm(max(now - 250 * 60, Calendar.current.startOfDay(for: now)))
            pullups.windowEnd = hhmm(now - 10 * 60)
        }
        context.insert(pullups)
        let gtgDone = ProcessInfo.processInfo.arguments.contains(gtgDoneArgument)
        let target = GTGStats.dailyTarget(pullups.snapshot(exerciseName: "Pullups"), now: now, timeZone: .current)
        let minutesAgo: [Double] = gtgDone ? (1...max(1, target)).map { Double($0) }
            : gtgClosed ? [245, 185, 125] : [90, 60, 30]
        for minutes in minutesAgo {
            context.insert(GTGSet(programId: pullups.id, exerciseId: "pullups", reps: 4, status: .done,
                                  at: now - minutes * 60))
        }
        context.insert(GTGProgram(exerciseId: "pushups", repsPerSet: 10, active: false, now: now - 6 * day))
        if ProcessInfo.processInfo.arguments.contains(maxTestDueArgument) {
            context.insert(ExerciseSettings(exerciseId: benchId, maxTestIntervalDays: 14, now: now))
        }
        let today = DayKey.string(now, timeZone: .current)
        let planKinds = planKindsVariant()
        if planKinds != "rest" {   // a rest day has no other plan
            context.insert(PlannedWorkout(date: today, name: "Push A", createdBy: "claude",
                                          rationale: "Chest is recovered and under its weekly target, so today leads with a heavy press.\n\nLegs are still recovering from Saturday's run: no squats or lunges.\nKeep the push-ups crisp and stop two reps short of failure.",
                                          docData: (try? JSONEncoder().encode(doc)) ?? Data()))
        }
        seedPlanKinds(planKinds, today: today, context: context, now: now)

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

    /// With `-eddy-demo-data`: `-eddy-demo-plan-kinds rest` makes today a rest day (GTG paused on rest days);
    /// `-eddy-demo-plan-kinds run` adds a morning easy run matched to this morning's Health run and an evening
    /// interval session still planned, with another Health run of today to link.
    static let planKindsArgument = "-eddy-demo-plan-kinds"

    static func planKindsVariant(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let index = arguments.firstIndex(of: planKindsArgument), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    @MainActor
    static func seedPlanKinds(_ variant: String?, today: String, context: ModelContext, now: Date) {
        let encoder = JSONEncoder()
        switch variant {
        case "rest":
            context.insert(PlannedWorkout(date: today, name: "Rest", createdBy: "claude",
                                          rationale: "Four training days in a row: legs and back need a full day.",
                                          docData: (try? encoder.encode(RestDoc(note: "Walk 30 min, mobility optional"))) ?? Data(),
                                          kind: .rest))
            if let settings = try? context.fetch(FetchDescriptor<UserSettings>()).first {
                var prefs = settings.notificationPrefs
                prefs.gtgPauseOnRestDays = true
                settings.notifications = prefs.merged(into: settings.notifications)
            }
        case "run":
            let morning = Calendar.current.startOfDay(for: now).addingTimeInterval(6.5 * 3_600)
            let health = ImportedActivity(hkUuid: "demo-run-today", type: "run", startedAt: morning,
                                          endedAt: morning.addingTimeInterval(2_530), distanceM: 8_200, hrAvg: 148, now: now)
            health.needsSync = false
            health.serverSeq = 1
            context.insert(health)
            let lunch = Calendar.current.startOfDay(for: now).addingTimeInterval(12.25 * 3_600)
            let extra = ImportedActivity(hkUuid: "demo-run-lunch", type: "run", startedAt: lunch,
                                         endedAt: lunch.addingTimeInterval(1_500), distanceM: 5_000, now: now)
            extra.needsSync = false
            extra.serverSeq = 2
            context.insert(extra)
            let easy = PlannedWorkout(
                date: today, name: "Easy run", createdBy: "claude",
                docData: (try? encoder.encode(RunDoc(type: .easy, distanceKm: 8, durationMin: 45,
                                                     pace: .init(from: "5:15", to: "5:30"), notes: "Flat route"))) ?? Data(),
                kind: .run, createdAt: now - 3_600)
            easy.startTime = "06:30"
            easy.statusValue = .done
            easy.activityId = health.id.wireString
            context.insert(easy)
            let intervals = PlannedWorkout(
                date: today, name: "Intervals", createdBy: "claude",
                docData: (try? encoder.encode(RunDoc(type: .intervals, durationMin: 50, hrZone: 4,
                                                     description: "6 × 800 m @ 5k pace, 2 min jog",
                                                     notes: "Track or flat loop"))) ?? Data(),
                kind: .run, createdAt: now - 3_000)
            intervals.startTime = "18:00"
            intervals.remindBeforeMin = 30
            context.insert(intervals)
        default:
            break
        }
    }
}
