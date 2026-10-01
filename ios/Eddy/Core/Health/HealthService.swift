import Foundation

/// Everything Eddy needs from Apple Health. `HealthKitService` is the only implementation that touches HealthKit;
/// tests use `FakeHealthService`.
protocol HealthService: AnyObject, Sendable {
    var isAvailable: Bool { get }
    /// Shows the Health permission sheet for any types not yet asked for.
    func requestAuthorization() async throws
    /// Workouts added or deleted since `anchor` (nil = everything). Excludes Eddy's own workouts and strength workouts.
    func workouts(after anchor: Data?) async throws -> HealthWorkoutBatch
    func bodyMass(after anchor: Data?) async throws -> HealthBodyMassBatch
    /// Most recent resting HR in the last 30 days, bpm.
    func latestRestingHeartRate() async throws -> Double?
    func profile() async throws -> HealthProfile
    func save(_ workout: HealthWorkoutToSave) async throws
    /// Starts observer queries (and background delivery) for workouts and body mass. Safe to call more than once.
    func startObserving(onChange: @escaping @Sendable () async -> Void) async
}
