import Foundation
import SwiftData

enum LocalStore {
    /// The user id whose rows this store holds.
    nonisolated static let ownerKey = "eddy.store.owner"

    /// Makes the store belong to `userId`. A forced sign-out (rejected refresh token) keeps local data, so the
    /// same user loses nothing; when a different account signs in, the previous user's rows, sync cursor and
    /// cached photos are wiped before anything syncs. Returns true when it wiped.
    @MainActor
    @discardableResult
    static func claim(for userId: String, defaults: UserDefaults, photos: PhotoStore = .shared,
                      _ context: ModelContext) throws -> Bool {
        let owner = defaults.string(forKey: ownerKey)
        defer { defaults.set(userId, forKey: ownerKey) }
        guard let owner, owner != userId else { return false }
        try wipeUserData(context)
        defaults.removeObject(forKey: SyncEngine.cursorKey)
        HealthDefaults.forgetImportState(in: defaults)
        try? photos.removeAll()
        return true
    }

    /// Removes every user-owned row (not reference data). Used on sign-out so a different
    /// account never sees the previous user's data. This is a local reset, not a sync delete.
    @MainActor
    static func wipeUserData(_ context: ModelContext) throws {
        try context.delete(model: WorkoutSet.self)
        try context.delete(model: WorkoutExercise.self)
        try context.delete(model: Workout.self)
        try context.delete(model: Routine.self)
        try context.delete(model: RoutineFolder.self)
        try context.delete(model: EquipmentProfile.self)
        try context.delete(model: UserSettings.self)
        try context.delete(model: Exercise.self, where: #Predicate { $0.userId != nil })
        try context.delete(model: RejectedChange.self)
        try context.delete(model: BodyMeasurement.self)
        try context.delete(model: ProgressPhoto.self)
        try context.delete(model: MuscleOverride.self)
        try context.delete(model: ExerciseSettings.self)
        try context.delete(model: PlannedWorkout.self)
        try context.delete(model: SkillGoal.self)
        try context.delete(model: SkillMeasurement.self)
        try context.delete(model: ImportedActivity.self)
        try context.delete(model: GTGSet.self)
        try context.delete(model: GTGProgram.self)
        try context.delete(model: FoodLog.self)
        try context.delete(model: SavedMeal.self)
        try context.delete(model: CustomFood.self)
        // Cached and reference foods carry no user data, but "Recent" (lastUsedAt) does.
        for food in try context.fetch(FetchDescriptor<Food>(predicate: #Predicate { $0.lastUsedAt != nil })) {
            food.lastUsedAt = nil
        }
        try context.save()
    }

    /// Number of rows waiting to be pushed.
    @MainActor
    static func pendingChanges(_ context: ModelContext) -> Int {
        SyncRegistry.types.reduce(0) { $0 + ((try? $1.fetchDirty(in: context).count) ?? 0) }
    }

    /// Number of rows the server rejected. They stay on this iPhone and are retried once edited.
    @MainActor
    static func rejectedChanges(_ context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<RejectedChange>())) ?? 0
    }
}
