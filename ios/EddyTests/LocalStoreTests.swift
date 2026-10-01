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

    /// A forced sign-out (rejected refresh token) keeps local data so the same user loses nothing. If a different
    /// account signs in next, the previous user's rows, cursor and cached photos must go before anything syncs.
    @Test func claimingTheStoreForADifferentUserWipesThePreviousUsersData() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let photos = PhotoStore(directory: FileManager.default.temporaryDirectory.appending(path: "eddy-claim-\(UUID().uuidString)"))
        let a = UUIDv7.string(), b = UUIDv7.string()

        try LocalStore.claim(for: a, defaults: defaults, photos: photos, context)   // first sign-in: nothing to wipe
        context.insert(BodyMeasurement(kind: "weight", value: 80, unit: "kg", at: t0))
        try context.save()
        defaults.set(42, forKey: SyncEngine.cursorKey)
        let cached = UUID()
        try photos.save(Data([1]), id: cached)

        try LocalStore.claim(for: a, defaults: defaults, photos: photos, context)   // same user again: keep
        #expect(try context.fetchCount(FetchDescriptor<BodyMeasurement>()) == 1)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 42)

        try LocalStore.claim(for: b, defaults: defaults, photos: photos, context)   // another account: wipe
        #expect(try context.fetchCount(FetchDescriptor<BodyMeasurement>()) == 0)
        #expect(defaults.object(forKey: SyncEngine.cursorKey) == nil)
        #expect(photos.load(id: cached) == nil)
        #expect(defaults.string(forKey: LocalStore.ownerKey) == b)
    }
}
