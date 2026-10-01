import Foundation
import SwiftData

enum LocalStore {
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
