import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor @Suite struct GuidedWorkoutRecorderTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try EddySchema.makeContainer(inMemory: true)
    }

    func recorder(planned: UUID? = nil) -> SwiftDataGuidedRecorder {
        SwiftDataGuidedRecorder(context: context, name: "10-min hip opener", routineId: nil, plannedWorkoutId: planned, startedAt: t0)
    }

    func hold(step: Int, item: Int = 0, exercise: String = "pigeon-stretch", side: GuidedSide?, secs: Double, at time: Date) -> LoggedHold {
        LoggedHold(stepIndex: step, itemIndex: item, setIndex: 0, exerciseId: exercise, trackingType: "hold_per_side",
                   side: side, holdS: secs, durationS: nil, reps: nil, completedAt: time)
    }

    @Test func firstRecordsCreateOneWorkoutOneExerciseAndPerSideSetsThatAreNotYetSynced() throws {
        let r = recorder()
        r.record(hold(step: 1, side: .left, secs: 40, at: at(50)))
        r.record(hold(step: 3, side: .right, secs: 40, at: at(95)))
        let workouts = try context.fetch(FetchDescriptor<Workout>())
        let exercises = try context.fetch(FetchDescriptor<WorkoutExercise>())
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>()).sorted { $0.sort < $1.sort }
        #expect(workouts.count == 1)
        #expect(workouts[0].name == "10-min hip opener")
        #expect(workouts[0].startedAt == t0)
        #expect(workouts[0].endedAt == nil)
        #expect(exercises.map(\.exerciseId) == ["pigeon-stretch"])
        #expect(sets.map(\.side) == ["left", "right"])
        #expect(sets.map(\.holdS) == [40, 40])
        #expect(sets.map(\.type) == ["normal", "normal"])
        #expect(sets.map(\.completedAt) == [at(50), at(95)])
        #expect(!workouts[0].needsSync && exercises.allSatisfy { !$0.needsSync } && sets.allSatisfy { !$0.needsSync })
        #expect(r.hasLoggedSets)
    }

    @Test func recordingTheSameStepTwiceUpdatesInsteadOfDuplicating() throws {
        let r = recorder()
        r.record(hold(step: 1, side: .left, secs: 12, at: at(22)))
        r.record(hold(step: 1, side: .left, secs: 40, at: at(80)))
        let sets = try context.fetch(FetchDescriptor<WorkoutSet>())
        #expect(sets.count == 1)
        #expect(sets[0].holdS == 40)
        #expect(sets[0].completedAt == at(80))
    }

    @Test func separateItemsGetSeparateWorkoutExercisesInOrder() throws {
        let r = recorder()
        r.record(hold(step: 1, item: 0, side: .left, secs: 40, at: at(50)))
        r.record(hold(step: 5, item: 2, exercise: "frog-stretch", side: nil, secs: 45, at: at(150)))
        let exercises = try context.fetch(FetchDescriptor<WorkoutExercise>()).sorted { $0.sort < $1.sort }
        #expect(exercises.map(\.exerciseId) == ["pigeon-stretch", "frog-stretch"])
        #expect(exercises.map(\.sort) == [0, 1])
    }

    @Test func finishStampsEndAndMarksEverythingForSync() throws {
        let planned = UUID()
        let r = recorder(planned: planned)
        r.record(hold(step: 1, side: .left, secs: 40, at: at(50)))
        let workout = try #require(try r.finish(endedAt: at(626)))
        #expect(workout.endedAt == at(626))
        #expect(workout.plannedWorkoutId == planned)
        #expect(workout.needsSync)
        #expect(try context.fetch(FetchDescriptor<WorkoutExercise>()).allSatisfy(\.needsSync))
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).allSatisfy(\.needsSync))
    }

    @Test func finishWithNothingLoggedReturnsNilAndWritesNothing() throws {
        let r = recorder()
        #expect(try r.finish(endedAt: at(5)) == nil)
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
    }

    @Test func discardDeletesTheUnsyncedRows() throws {
        // M1 convention (WorkoutSession.discard): rows of an unfinished workout never reached the server,
        // so they are deleted outright rather than tombstoned.
        let r = recorder()
        r.record(hold(step: 1, side: .left, secs: 40, at: at(50)))
        r.discard()
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutExercise>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).isEmpty)
        #expect(!r.hasLoggedSets)
        #expect(try Workout.active(in: context) == nil)
    }

    @Test func anUnfinishedGuidedWorkoutIsHeldBackFromSync() throws {
        let r = recorder()
        r.record(hold(step: 1, side: .left, secs: 40, at: at(50)))
        let workout = try #require(r.workout)
        #expect(try LiveWorkoutHoldback.heldIds(in: context).contains(workout.syncId))
        #expect(try Workout.fetchDirty(in: context).isEmpty)
        #expect(try WorkoutSet.fetchDirty(in: context).isEmpty)
    }
}
