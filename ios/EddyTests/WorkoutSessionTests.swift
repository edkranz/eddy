import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutSessionTests {
    func seededContext() throws -> ModelContext {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench", equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "split-squat", name: "Split Squat", trackingType: .repsPerSide,
                                muscles: [.init(muscleId: "quads", role: .primary)]))
        context.insert(Exercise(id: "pullups", name: "Pull-up", trackingType: .bodyweightReps,
                                muscles: [.init(muscleId: "lats", role: .primary)]))
        try context.save()
        return context
    }

    var clock: () -> Date { { t0 } }

    @Test func startFromAPlanRecordsThePlanAndProfile() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 6, repsMax: 10, weightKg: 60, rirTarget: 2)]),
        ])])
        let planId = UUID()
        let profileId = UUID()
        let session = try WorkoutSession.start(template: doc, name: "Push A", plannedWorkoutId: planId, defaultRestS: 120,
                                               profileId: profileId, in: context, clock: clock)
        #expect(session.workout.name == "Push A")
        #expect(session.workout.plannedWorkoutId == planId)
        #expect(session.workout.equipmentProfileId == profileId)
        #expect(session.workout.routineId == nil)
        #expect(session.exercises.map(\.exerciseId) == ["bench"])
        #expect(session.sets(for: session.exercises[0]).first?.targetRepsMax == 10)
    }

    @Test func startFromRoutineMaterialisesTemplate() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", superset: "A", restS: 90, notes: "pause",
                         sets: [TemplateSet(type: .warmup, repsMin: 10, weightKg: 40),
                                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 80, rirTarget: 2)]),
            TemplateItem(exerciseId: "split-squat", sets: [TemplateSet(repsMin: 10)]),
        ])])
        let routine = Routine(name: "Push", doc: doc)
        context.insert(routine)
        let session = try WorkoutSession.start(routine: routine, defaultRestS: 120, in: context, clock: clock)

        #expect(session.workout.name == "Push")
        #expect(session.workout.routineId == routine.id)
        #expect(session.workout.isInProgress)
        let exercises = session.exercises
        #expect(exercises.map(\.exerciseId) == ["bench", "split-squat"])
        #expect(exercises[0].superset == "A")
        #expect(exercises[0].restS == 90)
        #expect(exercises[1].restS == nil)   // no rest of its own: the workout's default applies
        #expect(session.restSeconds(after: exercises[1], defaultRestS: 120) == 120)
        #expect(exercises[0].notes == nil)           // the athlete's own note stays empty
        #expect(exercises[0].planNotes == "pause")   // the plan's cue is kept apart
        let bench = session.sets(for: exercises[0])
        #expect(bench.map(\.setType) == [.warmup, .normal])
        #expect(bench[1].weightKg == nil)                 // targets are hints, not logged values
        #expect(bench[1].reps == nil)
        #expect(bench[1].targetWeightKg == 80)
        #expect(bench[1].targetRepsMax == 8)
        #expect(bench[1].targetRir == 2)
        #expect(session.sets(for: exercises[1]).map(\.setSide) == [.left, .right])
    }

    @Test func planNotesGoToPlanNotesNotNotes() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", notes: "Pause on the chest", sets: [TemplateSet(repsMin: 6)]),
            TemplateItem(exerciseId: "split-squat", sets: [TemplateSet(repsMin: 10)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Push", defaultRestS: 120, in: context, clock: clock)
        let exercises = session.exercises
        #expect(exercises[0].planNotes == "Pause on the chest")
        #expect(exercises[0].notes == nil)
        #expect(exercises[1].planNotes == nil && exercises[1].notes == nil)
        // The athlete's note is theirs: editing it leaves the cue alone.
        try session.setNotes("Felt heavy", for: exercises[0])
        #expect(exercises[0].notes == "Felt heavy" && exercises[0].planNotes == "Pause on the chest")
    }

    @Test func maxTestTemplateSetStartsAsMaxTest() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 1, weightKg: 100, maxTest: true),
                                                     TemplateSet(repsMin: 5, weightKg: 80),
                                                     TemplateSet(repsMin: 5, weightKg: 80, maxTest: false)]),
            TemplateItem(exerciseId: "split-squat", sets: [TemplateSet(repsMin: 10, maxTest: true)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Test day", defaultRestS: 120, in: context, clock: clock)
        #expect(session.sets(for: session.exercises[0]).map(\.isMaxTest) == [true, false, false])
        // Both sides of a per-side set are tests.
        #expect(session.sets(for: session.exercises[1]).map(\.isMaxTest) == [true, true])
    }

    /// The coach marks a set as a max test after the workout started: completing it still stores the mark (#46).
    @Test func completingASetTheCurrentPlanMarksAsMaxTestStoresIt() throws {
        let context = try seededContext()
        let before = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 5, weightKg: 80), TemplateSet(repsMin: 5, weightKg: 80)]),
        ])])
        let plan = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Test day", docData: try JSONEncoder().encode(before))
        context.insert(plan)
        let session = try WorkoutSession.start(template: before, name: "Test day", plannedWorkoutId: plan.id,
                                               defaultRestS: 120, in: context, clock: clock)
        let sets = session.sets(for: session.exercises[0])
        #expect(sets.map(\.isMaxTest) == [false, false])

        var after = before
        after.blocks[0].items[0].sets[1].maxTest = true
        plan.docData = try JSONEncoder().encode(after)
        try context.save()

        try session.complete(sets[0])
        try session.complete(sets[1])
        #expect(sets.map(\.isMaxTest) == [false, true])
    }

    /// The athlete appended a set; the plan's max-test mark still reaches its set, and the appended one stays normal (#58).
    @Test func aPlannedMaxTestSetIsStoredAsOneAfterTheAthleteAddedASet() throws {
        let context = try seededContext()
        let before = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 5, weightKg: 80)]),
        ])])
        let plan = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Test day", docData: try JSONEncoder().encode(before))
        context.insert(plan)
        let session = try WorkoutSession.start(template: before, name: "Test day", plannedWorkoutId: plan.id,
                                               defaultRestS: 120, in: context, clock: clock)
        let extra = try session.addSet(to: session.exercises[0])
        var after = before
        after.blocks[0].items[0].sets[0].maxTest = true
        plan.docData = try JSONEncoder().encode(after)
        try context.save()

        let sets = session.sets(for: session.exercises[0])
        try session.complete(sets[0])
        try session.complete(extra)
        #expect(sets.map(\.isMaxTest) == [true, false])
    }

    /// The tick logs what the plan aims for (the top of its rep range, its load), not last time's.
    @Test func theTickLogsThePlansTargetsBeforeLastTimes() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80),
                                                     TemplateSet(repsMin: 6, repsMax: 8)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Push", defaultRestS: 120, in: context, clock: clock)
        let sets = session.sets(for: session.exercises[0])
        let lastTime = SetSnapshot(weightKg: 70, reps: 9)
        try session.complete(sets[0], fallback: lastTime)
        #expect(sets[0].weightKg == 80)
        #expect(sets[0].reps == 8)
        // No load in the plan: last time's.
        try session.complete(sets[1], fallback: lastTime)
        #expect(sets[1].weightKg == 70)
        #expect(sets[1].reps == 8)
    }

    @Test func anAddedSetAimsLikeTheLastSetOfItsType() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80, rirTarget: 2),
                                                     TemplateSet(type: .warmup, repsMax: 5, weightKg: 40)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Push", defaultRestS: 120, in: context, clock: clock)
        let added = try session.addSet(to: session.exercises[0])
        #expect(added.targets == SetTargets(repsMin: 6, repsMax: 8, weightKg: 80, rir: 2))
        #expect(added.weightKg == nil)
    }

    @Test func aSwapDropsTheLoadTargetsOfSetsStillToDo() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80),
                                                     TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Push", defaultRestS: 120, in: context, clock: clock)
        let wex = session.exercises[0]
        let sets = session.sets(for: wex)
        try session.complete(sets[0])
        try session.swapExercise(wex, to: "pullups")
        #expect(sets[0].weightKg == 80)
        #expect(sets[1].targetWeightKg == nil)
        #expect(sets[1].targets.reps == 8)
    }

    @Test func generatedWarmupsAreTargets() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        try session.insertWarmups([WarmupSet(weightKg: 40, reps: 5)], into: wex)
        let warmup = try #require(session.sets(for: wex).first)
        #expect(warmup.weightKg == nil)
        #expect(warmup.targetWeightKg == 40)
        try session.complete(warmup)
        #expect(warmup.weightKg == 40)
        #expect(warmup.reps == 5)
    }

    @Test func mutationsAreSavedImmediately() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = try #require(session.sets(for: wex).first)
        try session.update(set) { $0.weightKg = 100; $0.reps = 5 }

        // A second context on the same store sees everything: nothing is lost if the app dies now.
        let fresh = ModelContext(context.container)
        let resumed = try #require(try WorkoutSession.resume(in: fresh))
        #expect(resumed.workout.id == session.workout.id)
        let resumedExercise = try #require(resumed.exercises.first)
        let s = try #require(resumed.sets(for: resumedExercise).first)
        #expect(s.weightKg == 100)
        #expect(s.reps == 5)
    }

    @Test func addSetCopiesLoadAndAlternatesSide() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let bench = try session.addExercise("bench", restS: 120)
        try session.update(session.sets(for: bench)[0]) { $0.weightKg = 60 }
        let second = try session.addSet(to: bench)
        #expect(second.weightKg == 60)
        #expect(second.sort == 1)
        #expect(second.reps == nil)

        let split = try session.addExercise("split-squat", restS: 60)
        #expect(session.sets(for: split).map(\.setSide) == [.left, .right])
        #expect(try session.addSet(to: split).setSide == .left)
    }

    @Test func completeUsesPreviousWhenEmpty() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = session.sets(for: wex)[0]
        try session.complete(set, fallback: SetSnapshot(weightKg: 70, reps: 6))
        #expect(set.isCompleted)
        #expect(set.weightKg == 70)
        #expect(set.reps == 6)
        try session.uncomplete(set)
        #expect(!set.isCompleted)
    }

    /// Rest: the item's own, else the routine's default (`rest_s` on the doc), else Settings. The workout's "Rest"
    /// changes the default for every exercise without a rest of its own, and survives a relaunch.
    @Test func restResolvesItemThenRoutineDefaultThenSettings() throws {
        let context = try seededContext()
        let doc = TemplateDoc(restS: 45, blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", restS: 150, sets: [TemplateSet(repsMin: 5)]),
            TemplateItem(exerciseId: "pullups", sets: [TemplateSet(repsMin: 5)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Pull", defaultRestS: 120, in: context, clock: clock)
        let (bench, pullups) = (session.exercises[0], session.exercises[1])
        #expect(session.workoutRestS == 45)
        #expect(session.restSeconds(after: bench, defaultRestS: 120) == 150)
        #expect(session.restSeconds(after: pullups, defaultRestS: 120) == 45)

        try session.setWorkoutRest(60)
        #expect(session.restSeconds(after: pullups, defaultRestS: 120) == 60)
        #expect(session.restSeconds(after: bench, defaultRestS: 120) == 150)   // its own rest stays
        #expect(WorkoutSession(workout: session.workout, context: context).workoutRestS == 60)

        try session.setRest(nil, for: bench)   // the exercise's menu: "Workout default"
        #expect(session.restSeconds(after: bench, defaultRestS: 120) == 60)
        try session.setWorkoutRest(0)          // Off for the whole workout
        #expect(session.restSeconds(after: bench, defaultRestS: 120) == nil)

        let plain = try WorkoutSession.start(template: TemplateDoc(blocks: doc.blocks), name: "Pull", defaultRestS: 120,
                                             in: context, clock: clock)
        #expect(plain.workoutRestS == nil)
        #expect(plain.restSeconds(after: plain.exercises[1], defaultRestS: 120) == 120)
        try session.discard()
        #expect(WorkoutSession(workout: session.workout, context: context).workoutRestS == nil)   // forgotten
    }

    @Test func supersetRestIgnoresSameLabelFurtherDown() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let a = try session.addExercise("bench", restS: 90)
        let b = try session.addExercise("pullups", restS: 90)
        let mid = try session.addExercise("split-squat", restS: 90)
        let far = try session.addExercise("bench", restS: 90)
        a.superset = "A"; b.superset = "A"; far.superset = "A"   // the coach added a member of "A" further down
        #expect(session.restSeconds(after: a, defaultRestS: 120) == nil)   // mid-run: straight on
        #expect(session.restSeconds(after: b, defaultRestS: 120) == 90)    // end of its run: rest
        #expect(session.restSeconds(after: mid, defaultRestS: 120) == 90)
        #expect(session.restSeconds(after: far, defaultRestS: 120) == 90)
    }

    @Test func removeReorderSwapAndSuperset() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let a = try session.addExercise("bench", restS: 120)
        let b = try session.addExercise("pullups", restS: 120)
        let c = try session.addExercise("split-squat", restS: 120)
        try session.moveExercises(from: [2], to: 0)
        #expect(session.exercises.map(\.exerciseId) == ["split-squat", "bench", "pullups"])
        try session.setSuperset(a, members: [b.id])
        #expect(a.superset == "A" && b.superset == "A")
        #expect(session.supersetMembers(of: a) == [b.id])
        #expect(session.restSeconds(after: a, defaultRestS: 90) == nil)   // mid-superset: go straight on
        #expect(session.restSeconds(after: b, defaultRestS: 90) == 120)
        try session.swapExercise(b, to: "bench")
        #expect(b.exerciseId == "bench")
        try session.removeExercise(c)
        #expect(session.exercises.map(\.sort) == [0, 1])
        #expect(try context.fetch(FetchDescriptor<WorkoutExercise>()).count == 2)   // hard-deleted: never synced
    }

    @Test func draggingASupersetMemberMovesItsPartnersToo() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        _ = try session.addExercise("bench", restS: 120)
        let b = try session.addExercise("pullups", restS: 120)
        let c = try session.addExercise("split-squat", restS: 120)
        try session.setSuperset(b, members: [c.id])
        try session.moveExercises(from: [2], to: 0)
        #expect(session.exercises.map(\.exerciseId) == ["pullups", "split-squat", "bench"])
    }

    @Test func addToSupersetMovesMembersTogetherAndRemovalDissolves() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let a = try session.addExercise("bench", restS: 120)
        let b = try session.addExercise("pullups", restS: 120)
        let c = try session.addExercise("split-squat", restS: 120)
        try session.setSuperset(a, members: [c.id])
        #expect(session.exercises.map(\.id) == [a.id, c.id, b.id])
        #expect(session.exercises.map(\.superset) == ["A", "A", nil])
        #expect(session.restSeconds(after: a, defaultRestS: 90) == nil)
        try session.removeFromSuperset(c)
        #expect(session.exercises.map(\.superset) == [nil, nil, nil])
    }

    @Test func insertWarmupsGoFirst() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        try session.insertWarmups([WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 40, reps: 5)], into: wex)
        #expect(session.sets(for: wex).map(\.setType) == [.warmup, .warmup, .normal])
        #expect(session.sets(for: wex).map(\.sort) == [0, 1, 2])
    }

    @Test func finishDropsUnfinishedAndMarksAllForSync() throws {
        let context = try seededContext()
        let start = t0
        var now = t0
        let session = try WorkoutSession.startEmpty(in: context, clock: { now })
        let bench = try session.addExercise("bench", restS: 120)
        let unused = try session.addExercise("pullups", restS: 120)
        _ = unused
        try session.addSet(to: bench)
        let sets = session.sets(for: bench)
        try session.update(sets[0]) { $0.weightKg = 100; $0.reps = 5; $0.rir = 1 }
        try session.complete(sets[0])
        now = start.addingTimeInterval(1_800)
        let summary = try session.finish()

        #expect(session.workout.endedAt == now)
        #expect(session.workout.needsSync)
        #expect(session.exercises.map(\.exerciseId) == ["bench"])
        #expect(session.sets(for: bench).count == 1)
        #expect(summary.completedSets == 1)
        #expect(summary.durationS == 1_800)
        #expect(summary.volumeKg == 500)
        #expect(summary.prs.first?.exerciseId == "bench")
        #expect(try WorkoutSession.resume(in: context) == nil)
        #expect(try LiveWorkoutHoldback.heldIds(in: context).isEmpty)
    }

    @Test func discardRemovesEverything() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        try session.addExercise("bench", restS: 120)
        try session.discard()
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).isEmpty)
    }

    // MARK: Staged field edits and cached reads (perf H1)

    @Test func aStagedEditChangesTheRowAndSavesOnFlush() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = try #require(session.sets(for: wex).first)
        var changes = 0
        session.onChange = { changes += 1 }
        let revision = session.revision

        session.stage(set) { $0.weightKg = 62.5 }
        session.stage(set) { $0.reps = 8 }
        #expect(set.weightKg == 62.5)
        #expect(set.needsSync)
        #expect(session.revision == revision)            // the list is not re-read per keystroke
        #expect(changes == 0)                            // nor the Live Activity rebuilt
        #expect(session.hasPendingEdits)
        let unsaved = try #require(try WorkoutSet.forExercise(wex.id, in: ModelContext(context.container)).first)
        #expect(unsaved.weightKg == nil)

        session.flushPendingEdits()
        #expect(!session.hasPendingEdits)
        #expect(changes == 1)
        let saved = try #require(try WorkoutSet.forExercise(wex.id, in: ModelContext(context.container)).first)
        #expect(saved.weightKg == 62.5)
        #expect(saved.reps == 8)
        session.flushPendingEdits()                      // nothing pending: no save, no change
        #expect(changes == 1)
    }

    @Test func tickingASetSavesWhatWasTyped() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = try #require(session.sets(for: wex).first)
        session.stage(set) { $0.weightKg = 70 }
        try session.complete(set)
        #expect(!session.hasPendingEdits)
        let saved = try #require(try WorkoutSet.forExercise(wex.id, in: ModelContext(context.container)).first)
        #expect(saved.weightKg == 70)
        #expect(saved.isCompleted)
    }

    @Test func aStagedEditSavesItselfAfterThePause() async throws {
        let context = try seededContext()
        let w = Workout(name: "W", startedAt: t0, createdAt: t0, updatedAt: t0)
        context.insert(w)
        try context.save()
        let session = WorkoutSession(workout: w, context: context, defaults: makeDefaults(), clock: clock, saveDelay: .zero)
        let wex = try session.addExercise("bench", restS: 120)
        let set = try #require(session.sets(for: wex).first)
        session.stage(set) { $0.reps = 5 }
        for _ in 0..<1_000 where session.hasPendingEdits { await Task.yield() }
        #expect(!session.hasPendingEdits)
        #expect(try WorkoutSet.forExercise(wex.id, in: ModelContext(context.container)).first?.reps == 5)
    }

    /// A redraw of 6 exercises × 4 sets used to fetch once per exercise per read (sets(for:) in the cursor, the
    /// section, the stats) and once per row for the library row: now 3 fetches per change, none per keystroke.
    @Test func readsAreFetchedOncePerChange() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        for _ in 0..<6 {
            let wex = try session.addExercise("bench", restS: 120)
            for _ in 0..<3 { try session.addSet(to: wex) }
        }
        func redraw() {
            for wex in session.exercises {
                _ = session.exercise(for: wex)
                for _ in 0..<4 { _ = session.sets(for: wex) }
            }
        }
        let start = session.fetchCount
        redraw()
        redraw()
        #expect(session.fetchCount - start == 3)
        #expect(session.exercises.count == 6)
        #expect(session.exercises.allSatisfy { session.sets(for: $0).count == 4 })

        let set = session.sets(for: session.exercises[2])[1]
        session.stage(set) { $0.weightKg = 80 }
        redraw()
        #expect(session.fetchCount - start == 3)          // typing re-reads nothing

        try session.addSet(to: session.exercises[0])
        redraw()
        #expect(session.fetchCount - start == 6)
        #expect(session.sets(for: session.exercises[0]).count == 5)
    }

    @Test func workoutNotesAreSavedTrimmedAndClearable() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(repsMin: 6, repsMax: 10, weightKg: 60, rirTarget: 2)]),
        ])])
        let session = try WorkoutSession.start(template: doc, name: "Push", defaultRestS: 120, in: context, clock: clock)
        try session.setWorkoutNotes("  Felt strong  ")
        #expect(session.workout.notes == "Felt strong")
        try session.setWorkoutNotes("   ")
        #expect(session.workout.notes == nil)
    }
}
