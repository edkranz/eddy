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
        #expect(exercises[1].restS == 120)
        #expect(exercises[0].notes == "pause")
        let bench = session.sets(for: exercises[0])
        #expect(bench.map(\.setType) == [.warmup, .normal])
        #expect(bench[1].weightKg == 80)
        #expect(bench[1].reps == nil)                     // targets are hints, not logged values
        #expect(bench[1].targetRepsMax == 8)
        #expect(bench[1].targetRir == 2)
        #expect(session.sets(for: exercises[1]).map(\.setSide) == [.left, .right])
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
}
