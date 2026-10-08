import Foundation

/// GET /v1/strava: the user's Strava connection as the backend sees it (the Strava gateway's link, cached briefly).
struct StravaStatus: Decodable, Equatable, Sendable {
    /// False when the server has no gateway key or the gateway can't be reached: nothing can be connected right now.
    var available: Bool
    var connected: Bool
    var athleteName: String?
    var connectedAt: String?
    /// Uploads stopped: Strava needs the user to connect again (a permission was unticked, or access was revoked).
    var needsReconnect: Bool

    enum CodingKeys: String, CodingKey {
        case available, connected
        case athleteName = "athlete_name"
        case connectedAt = "connected_at"
        case needsReconnect = "needs_reconnect"
    }
}

struct StravaConnectResponse: Decodable, Sendable {
    let connectURL: URL
    enum CodingKeys: String, CodingKey { case connectURL = "connect_url" }
}

protocol StravaAPI: Sendable {
    func stravaStatus(refresh: Bool) async throws -> StravaStatus
    /// A one-time URL that starts Strava consent; it ends at `eddy://strava/connected?…`.
    func stravaConnectURL() async throws -> URL
    func stravaDisconnect() async throws
}

extension APIClient: StravaAPI {
    func stravaStatus(refresh: Bool) async throws -> StravaStatus {
        try await send(Endpoints.stravaStatus(refresh: refresh))
    }
    func stravaConnectURL() async throws -> URL {
        try await send(Endpoints.stravaConnect(), as: StravaConnectResponse.self).connectURL
    }
    func stravaDisconnect() async throws {
        _ = try await sendData(Endpoints.stravaDisconnect())
    }
}

/// Where the Strava gateway sends the browser after consent: `eddy://strava/connected?status=connected&athlete=<id>&name=<first>`
/// or `…?status=error&reason=denied|missing_scope|exchange_failed|client_revoked`.
/// Only the outcome is read: any page or app can produce an `eddy://` URL, so the athlete id and name are never trusted.
/// A `connected` callback only prompts a fresh status check with the server, which asks the gateway.
enum StravaCallback: Equatable, Sendable {
    case connected
    case failed(reason: String)

    static let scheme = "eddy"

    /// Nil for any URL that isn't the Strava connect callback.
    static func parse(_ url: URL) -> StravaCallback? {
        guard url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "strava", url.path() == "/connected",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let value = { (name: String) in items.first { $0.name == name }?.value }
        switch value("status") {
        case "connected":
            return .connected
        default:
            return .failed(reason: value("reason") ?? "unknown")
        }
    }

    /// Short copy for a failed connect.
    static func message(forReason reason: String) -> String {
        switch reason {
        case "denied": "Strava access wasn't allowed."
        case "missing_scope": "Allow Eddy to upload activities, then try again."
        default: "Couldn't connect Strava. Try again."
        }
    }
}
