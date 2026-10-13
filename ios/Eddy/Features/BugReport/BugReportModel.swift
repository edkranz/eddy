import Foundation
import Observation

/// The report sheet's state: the user's words (kept as a draft until the report is sent, so a failed send, a closed
/// app or a crash loses nothing), the telemetry captured when it opened, and the send.
@MainActor
@Observable
final class BugReportModel {
    struct Draft: Codable, Equatable {
        var title = ""
        var description = ""
    }

    static let draftKey = "eddy.bugReport.draft"

    let telemetry: BugTelemetry
    var title: String
    var details: String
    private(set) var isSending = false
    private(set) var result: BugReportResponse?
    var errorMessage: String?
    @ObservationIgnored private let api: any BugReportAPI
    @ObservationIgnored private let defaults: UserDefaults

    init(telemetry: BugTelemetry, api: any BugReportAPI, defaults: UserDefaults) {
        self.telemetry = telemetry
        self.api = api
        self.defaults = defaults
        let draft = defaults.data(forKey: Self.draftKey).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
        title = draft?.title ?? ""
        details = draft?.description ?? ""
    }

    var trimmedDetails: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isOverLimit: Bool { trimmedDetails.count > BugReportRequest.maxDescription }
    var canSend: Bool { !trimmedDetails.isEmpty && !isOverLimit && !isSending }
    var hasText: Bool { !trimmedDetails.isEmpty || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// The issue's title as it will be sent.
    var issueTitle: String { BugReportRequest.title(title, description: details) }

    func saveDraft() {
        guard hasText else { return discardDraft() }
        let data = try? JSONEncoder().encode(Draft(title: title, description: details))
        defaults.set(data, forKey: Self.draftKey)
    }

    func discardDraft() {
        defaults.removeObject(forKey: Self.draftKey)
    }

    func send() async {
        guard canSend else { return }
        isSending = true
        defer { isSending = false }
        saveDraft()
        let request = BugReportRequest(title: issueTitle, description: trimmedDetails, telemetry: telemetry)
        do {
            let response = try await api.sendBugReport(request)
            discardDraft()
            result = response
            Breadcrumbs.add(.action, "Bug report sent (\(response.status.rawValue))")
        } catch {
            errorMessage = Self.message(for: error)
            Breadcrumbs.add(.error, "Bug report: \(errorMessage ?? "")")
        }
    }

    /// The text stays in the sheet (and in the draft) whatever went wrong.
    nonisolated static func message(for error: Error) -> String {
        switch error as? APIError {
        case .transport: "You're offline. The report stays here: send it again when you're back online."
        case .server(413, _, _): "The report is too large to send. Shorten the description."
        case .server(429, _, _): "Too many reports for now. Try again in a while."
        default: APIError.message(for: error)
        }
    }
}
