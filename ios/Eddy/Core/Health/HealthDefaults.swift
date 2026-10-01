import Foundation

/// UserDefaults keys for Apple Health state (per device, never synced).
enum HealthDefaults {
    static let requested = "eddy.health.requested"
    static let workoutAnchor = "eddy.health.anchor.workouts"
    static let bodyMassAnchor = "eddy.health.anchor.bodyMass"
    /// Epoch seconds. Only Eddy workouts ending after this are written to Health (set on first authorization).
    static let exportSince = "eddy.health.exportSince"
    static let exportedWorkoutIds = "eddy.health.exportedWorkoutIds"
    static let useHealthRestingHR = "eddy.health.useHealthRestingHR"
    static let onboardingDismissed = "eddy.health.onboardingDismissed"
    static let lastImportAt = "eddy.health.lastImportAt"
    static let debugIncludeOwnSource = "eddy.health.debugIncludeOwnSource"
    /// Written by SyncEngine (00-contracts §5); 0 or missing means the first pull has not happened.
    static let syncCursor = SyncEngine.cursorKey
}
