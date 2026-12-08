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

/// The coach's records for UI-test runs (no network): a week with a strength day, a run and a rest day, one active
/// limitation, an overdue task and a conditional one. `-eddy-ui-coach-empty` leaves the week empty.
struct UITestCoachService: CoachAPI {
    static let emptyArgument = "-eddy-ui-coach-empty"
    var arguments: [String] = ProcessInfo.processInfo.arguments

    private static let days = """
        [{"weekday":1,"sessions":[{"kind":"strength","start_time":"07:00","note":"Heavy day"}]},
         {"weekday":3,"sessions":[{"kind":"run","run":{"v":1,"type":"easy","distance_km":8,"pace":{"from":"5:30","to":"5:50"}}}]},
         {"weekday":7,"sessions":[{"kind":"rest","note":"Walk"}]}]
        """

    func checkIn(limitationId: String, status: String) async throws {}

    func coach() async throws -> CoachSnapshot {
        let days = arguments.contains(Self.emptyArgument) ? "[]" : Self.days
        let json = """
            {"weekly_schedule":{"days":\(days)},
             "limitations":[{"id":"l1","area":"Left shoulder","muscle_ids":["shoulders"],"exercise_ids":[],"status":"active",
                             "rule":"No overhead pressing","started_on":"2026-10-01","resolved_on":null}],
             "coach_tasks":[{"id":"t1","title":"Retest bench","due_on":"2026-10-20","condition":null,"status":"open","outcome":null,"done_at":null,"due":true},
                            {"id":"t2","title":"Review the deload","due_on":null,"condition":"After week 4","status":"open","outcome":null,"done_at":null,"due":false}],
             "coach_notes":"Trains mornings before work."}
            """
        return try JSONDecoder().decode(CoachSnapshot.self, from: Data(json.utf8))
    }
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

/// Strava for UI-test runs (no network): disconnected, unless launched with `-eddy-ui-strava-connected`. Connecting
/// succeeds at once as "Eddie" (the Settings section skips the browser in UI tests).
actor UITestStravaService: StravaAPI {
    static let connectedArgument = "-eddy-ui-strava-connected"
    static let connectedCallback = URL(string: "eddy://strava/connected?status=connected&athlete=1&name=Eddie")!

    private var connected: Bool

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        connected = arguments.contains(Self.connectedArgument)
    }

    func stravaStatus(refresh: Bool) async throws -> StravaStatus {
        StravaStatus(available: true, connected: connected, athleteName: connected ? "Eddie" : nil,
                     connectedAt: connected ? "2026-10-01T09:00:00.000Z" : nil, needsReconnect: false)
    }

    func stravaConnectURL() async throws -> URL {
        connected = true   // as if the athlete agreed on Strava
        return URL(string: "https://strava.eddy.au/connect?ticket=ui-test")!
    }

    func stravaDisconnect() async throws {
        connected = false
    }
}

/// Settings › Account for UI-test runs (no network): deletion succeeds after a short pause, unless launched with
/// `-eddy-ui-account-offline`, which fails every call as if offline (a deletion then can't be confirmed). Export
/// serves a header and one page with one workout, and import reports one imported row.
struct UITestAccountService: AccountDataAPI {
    static let offlineArgument = "-eddy-ui-account-offline"

    private let offline: Bool

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        offline = arguments.contains(Self.offlineArgument)
    }

    private func checkOnline() throws {
        if offline { throw APIError.transport("The Internet connection appears to be offline.") }
    }

    func deleteAccount() async throws {
        try checkOnline()
        try await Task.sleep(for: .milliseconds(300))
    }

    func checkAccount() async throws {
        try checkOnline()
    }

    func exportHead() async throws -> Data {
        try checkOnline()
        let document = #"{"format":"eddy-export","version":1,"exported_at":"2026-10-09T08:00:00.000Z","user":{"id":"ui"},"settings":null}"#
        return Data(#"{"document":\#(document),"next":"page-1"}"#.utf8)
    }

    func exportPage(cursor: String) async throws -> Data {
        try checkOnline()
        return Data(#"{"section":"workouts","rows":[{"id":"w1","name":"Push"}],"next":null}"#.utf8)
    }

    func importAccount(part: Data) async throws -> AccountImportSummary {
        try checkOnline()
        let counts = AccountImportSummary.Counts(received: 1, applied: 1, skipped: 0, rejected: 0)
        return AccountImportSummary(sections: ["workouts": counts], totals: counts)
    }

    func finishImport() async throws -> Bool {
        try checkOnline()
        return true
    }
}
