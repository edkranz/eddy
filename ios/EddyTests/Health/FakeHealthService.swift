import Foundation
@testable import Eddy

/// In-memory HealthService. Tests run on the main actor one at a time, hence @unchecked Sendable.
final class FakeHealthService: HealthService, @unchecked Sendable {
    var isAvailable = true
    var workoutBatches: [HealthWorkoutBatch] = []
    var bodyMassBatches: [HealthBodyMassBatch] = []
    var restingHR: Double?
    var healthProfile = HealthProfile(birthYear: nil, sex: nil)
    var saveError: (any Error)?

    private(set) var authorizationRequests = 0
    private(set) var workoutAnchorsSeen: [Data?] = []
    private(set) var saved: [HealthWorkoutToSave] = []
    private(set) var observing = false
    /// Runs while the (fake) permission sheet is up.
    var onRequestAuthorization: (@MainActor () -> Void)?

    func requestAuthorization() async throws {
        authorizationRequests += 1
        await onRequestAuthorization?()
    }

    func workouts(after anchor: Data?) async throws -> HealthWorkoutBatch {
        workoutAnchorsSeen.append(anchor)
        return workoutBatches.isEmpty ? HealthWorkoutBatch(added: [], deleted: [], newAnchor: anchor) : workoutBatches.removeFirst()
    }

    func bodyMass(after anchor: Data?) async throws -> HealthBodyMassBatch {
        bodyMassBatches.isEmpty ? HealthBodyMassBatch(added: [], deleted: [], newAnchor: anchor) : bodyMassBatches.removeFirst()
    }

    func latestRestingHeartRate() async throws -> Double? { restingHR }

    func profile() async throws -> HealthProfile { healthProfile }

    func save(_ workout: HealthWorkoutToSave) async throws {
        if let saveError { throw saveError }
        saved.append(workout)
    }

    func startObserving(onChange: @escaping @Sendable () async -> Void) async { observing = true }
}

extension HealthWorkout {
    /// 50 min run, 10 km, HR 165/182, 120 m climb, no descent metadata.
    static let sampleRun = HealthWorkout(
        uuid: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!, type: .run,
        start: Date(timeIntervalSince1970: 1_790_000_000), end: Date(timeIntervalSince1970: 1_790_003_000),
        distanceM: 10_000, hrAvg: 165, hrMax: 182, ascentM: 120, descentM: nil
    )
}
