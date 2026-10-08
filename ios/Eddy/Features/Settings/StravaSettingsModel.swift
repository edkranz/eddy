import AuthenticationServices
import Foundation
import Observation

/// Settings › Strava. Strava is a connection, not a sign-in: the backend asks the Strava gateway for a consent URL,
/// the app opens it in a web authentication session, and the gateway returns to `eddy://strava/connected`.
/// The status is fetched when Settings opens and after the connect callback; nothing polls.
@MainActor
@Observable
final class StravaSettingsModel {
    enum Phase: Equatable {
        case loading
        /// The server can't reach Strava right now (or isn't set up for it).
        case unavailable
        case disconnected
        case connected
    }

    /// nil until the first status answer.
    private(set) var status: StravaStatus?
    private(set) var isWorking = false
    private(set) var errorMessage: String?

    private let api: any StravaAPI

    init(api: any StravaAPI) {
        self.api = api
    }

    var phase: Phase {
        guard let status else { return errorMessage == nil ? .loading : .unavailable }
        if status.connected { return .connected }
        return status.available ? .disconnected : .unavailable
    }

    var athleteName: String? { status?.athleteName }
    var needsReconnect: Bool { status?.needsReconnect ?? false }

    /// "Connected as Eddie", or "Connected" when Strava gave no name.
    var connectedLabel: String {
        guard let name = athleteName, !name.isEmpty else { return "Connected" }
        return "Connected as \(name)"
    }

    func load(refresh: Bool = false) async {
        do {
            status = try await api.stravaStatus(refresh: refresh)
            errorMessage = nil
        } catch {
            if status == nil { errorMessage = "Couldn't check Strava. \(APIKeysViewModel.describe(error))" }
        }
    }

    /// Gets a consent URL, lets `authenticate` open it and wait for the `eddy://` callback, then re-checks the status.
    func connect(authenticate: (URL) async throws -> URL) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        let callback: URL
        do {
            let url = try await api.stravaConnectURL()
            callback = try await authenticate(url)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            errorMessage = "Couldn't connect Strava. \(APIKeysViewModel.describe(error))"
            return
        }
        switch StravaCallback.parse(callback) {
        case .connected:
            // The callback's parameters are not trusted: what the server reports (from the gateway) is the state.
            do {
                status = try await api.stravaStatus(refresh: true)
            } catch {
                errorMessage = "Couldn't check Strava. \(APIKeysViewModel.describe(error))"
            }
        case .failed(let reason):
            errorMessage = StravaCallback.message(forReason: reason)
            // A missing permission still links the athlete (the gateway saves the grant): show what the server has now.
            if let fresh = try? await api.stravaStatus(refresh: true) { status = fresh }
        case nil:
            errorMessage = StravaCallback.message(forReason: "unknown")
        }
    }

    func disconnect() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        do {
            try await api.stravaDisconnect()
            status = StravaStatus(available: true, connected: false, athleteName: nil, connectedAt: nil, needsReconnect: false)
        } catch {
            errorMessage = "Couldn't disconnect Strava. \(APIKeysViewModel.describe(error))"
        }
    }
}
