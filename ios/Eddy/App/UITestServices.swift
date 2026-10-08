import Foundation

/// Health for UI-test runs: off, unless launched with `-eddy-ui-health`, which grants access after a short
/// delay (no data) so the connect flow can be driven without HealthKit.
final class UITestHealthService: HealthService {
    static let argument = "-eddy-ui-health"

    static func make(arguments: [String] = ProcessInfo.processInfo.arguments) -> any HealthService {
        arguments.contains(argument) ? UITestHealthService() : DisabledHealthService()
    }

    var isAvailable: Bool { true }
    func requestAuthorization() async throws { try await Task.sleep(for: .seconds(1)) }
    func workouts(after anchor: Data?) async throws -> HealthWorkoutBatch {
        try await Task.sleep(for: .seconds(1))
        return HealthWorkoutBatch(added: [], deleted: [], newAnchor: anchor)
    }
    func bodyMass(after anchor: Data?) async throws -> HealthBodyMassBatch { HealthBodyMassBatch(added: [], deleted: [], newAnchor: anchor) }
    func latestRestingHeartRate() async throws -> Double? { nil }
    func profile() async throws -> HealthProfile { HealthProfile(birthYear: nil, sex: nil) }
    func save(_ workout: HealthWorkoutToSave) async throws {}
    func startObserving(onChange: @escaping @Sendable () async -> Void) async {}
}

/// Two keys for the API keys screen in UI-test runs (no network).
struct UITestAPIKeysService: APIKeysService {
    func list() async throws -> [APIKeySummary] {
        [APIKeySummary(id: "k1", name: "My agent", prefix: "eddy_sk_3f9a", createdAt: "2026-09-01T09:00:00.000Z",
                       lastUsedAt: "2026-10-04T07:12:00.000Z", revokedAt: nil),
         APIKeySummary(id: "k2", name: "Morning routine", prefix: "eddy_sk_81c2", createdAt: "2026-09-10T09:00:00.000Z",
                       lastUsedAt: nil, revokedAt: nil)]
    }

    func create(name: String) async throws -> CreatedAPIKey {
        CreatedAPIKey(id: "k3", name: name, prefix: "eddy_sk_77d0", key: "eddy_sk_77d0_example_key_for_ui_tests",
                      createdAt: "2026-10-05T09:00:00.000Z")
    }

    func revoke(id: String) async throws {}
}

/// The "Connect an agent" content for UI-test runs (no network): the JSON a test passes in the launch environment
/// (EddyTests/Fixtures/agent-setup.json), or offline when there is none. Cached per launch, so one run's content
/// never shows in the next.
enum UITestAgentSetup {
    static let environmentKey = "EDDY_UI_AGENT_SETUP"

    static let cacheURL = URL.temporaryDirectory
        .appending(path: "agent-setup-uitest-\(ProcessInfo.processInfo.processIdentifier).json")

    @Sendable static func fetch() async throws -> Data {
        guard let json = ProcessInfo.processInfo.environment[environmentKey] else {
            throw APIError.transport("The Internet connection appears to be offline.")
        }
        return Data(json.utf8)
    }
}
