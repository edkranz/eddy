import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct LocalStoreTests {
    @Test func wipeRemovesUserRowsButKeepsReference() throws {
        let context = try makeContext()
        context.insert(Exercise(id: "pushups", name: "Pushups"))
        context.insert(Exercise(id: UUIDv7.string(), userId: "0192a000-0000-7000-8000-00000000000a", name: "Mine", needsSync: true))
        let w = Workout(name: "W", startedAt: t0, endedAt: t0)
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0)
        context.insert(w); context.insert(e)
        context.insert(WorkoutSet(workoutExerciseId: e.id, sort: 0, reps: 5))
        context.insert(Routine(name: "R"))
        context.insert(RoutineFolder(name: "F"))
        context.insert(EquipmentProfile(name: "Gym"))
        context.insert(UserSettings(id: UUIDv7.make()))
        try context.save()
        #expect(LocalStore.pendingChanges(context) == 7)

        try LocalStore.wipeUserData(context)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.id) == ["pushups"])
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Routine>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).isEmpty)
        #expect(LocalStore.pendingChanges(context) == 0)
    }
}
