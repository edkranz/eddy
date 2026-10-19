import Foundation

/// What the user is sending: a bug, or a suggestion for something Eddy could do but doesn't (the issue's label).
enum BugReportKind: String, Codable, Sendable, CaseIterable {
    case bug, feature
}

/// POST /v1/bug-reports: the user's words and the telemetry. The server opens a GitHub issue, or queues the report
/// when GitHub can't be reached and posts it later.
struct BugReportRequest: Encodable, Equatable, Sendable {
    static let maxTitle = 120
    static let maxDescription = 8000

    var title: String
    var description: String
    var telemetry: BugTelemetry
    var kind: BugReportKind = .bug

    /// The body as sent: `BugTelemetry`'s encoder (snake_case keys, ISO 8601 dates), the telemetry trimmed to fit.
    func body() throws -> Data {
        var request = self
        request.telemetry = telemetry.trimmed()
        return try BugTelemetry.makeEncoder().encode(request)
    }

    /// The issue title: the typed title, else the description's first non-empty line; cut to `maxTitle` characters.
    static func title(_ typed: String, description: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmed.isEmpty
            ? description.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            : trimmed
        guard source.count > maxTitle else { return source }
        return String(source.prefix(maxTitle - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// The server's answer (201).
struct BugReportResponse: Decodable, Equatable, Sendable {
    enum Status: String, Decodable, Sendable {
        /// The issue is on GitHub.
        case posted
        /// Kept by the server until GitHub is reachable.
        case queued
    }

    var id: String
    var status: Status
    var issueNumber: Int?
    var issueURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, status
        case issueNumber = "issue_number"
        case issueURL = "issue_url"
    }
}

protocol BugReportAPI: Sendable {
    func sendBugReport(_ request: BugReportRequest) async throws -> BugReportResponse
}

extension APIClient: BugReportAPI {
    func sendBugReport(_ request: BugReportRequest) async throws -> BugReportResponse {
        try await send(Endpoints.bugReport(try request.body()))
    }
}

extension Endpoints {
    static func bugReport(_ body: Data) -> Endpoint {
        Endpoint(method: .post, path: "/v1/bug-reports", body: body, contentType: "application/json")
    }
}

/// Bug reports in UI-test runs (no network): posted as issue #42 (a feature suggestion as #43, so a test can see the
/// kind arrived) after a moment, or queued with `-eddy-ui-bug-report-queued`.
struct UITestBugReportService: BugReportAPI {
    static let queuedArgument = "-eddy-ui-bug-report-queued"

    func sendBugReport(_ request: BugReportRequest) async throws -> BugReportResponse {
        try await Task.sleep(for: .milliseconds(600))
        if ProcessInfo.processInfo.arguments.contains(Self.queuedArgument) {
            return BugReportResponse(id: "0192a000-0000-7000-8000-0000000000b2", status: .queued)
        }
        let number = request.kind == .feature ? 43 : 42
        return BugReportResponse(id: "0192a000-0000-7000-8000-0000000000b1", status: .posted, issueNumber: number,
                                 issueURL: URL(string: "https://github.com/edkranz/eddy/issues/\(number)"))
    }
}
