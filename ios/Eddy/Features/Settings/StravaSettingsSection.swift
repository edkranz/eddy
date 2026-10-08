import AuthenticationServices
import SwiftUI

/// Settings › Strava: connect, the auto-upload switch (synced in `preferences.strava_auto_upload`) and disconnect.
struct StravaSettingsSection: View {
    let model: StravaSettingsModel
    let autoUpload: Bool
    let setAutoUpload: (Bool) -> Void
    /// UI-test runs answer the connect without a browser.
    var isUITesting = false
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var confirmDisconnect = false

    var body: some View {
        EddyListSection {
            switch model.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("stravaLoading")
            case .unavailable:
                // No status at all (offline, say): the load error says why.
                Text(model.status == nil ? (model.errorMessage ?? Self.unavailableText) : Self.unavailableText)
                    .foregroundStyle(.ink2)
                    .accessibilityIdentifier("stravaUnavailable")
            case .disconnected:
                connectButton("Connect Strava")
            case .connected:
                Text(model.connectedLabel)
                    .accessibilityIdentifier("stravaConnected")
                if model.needsReconnect {
                    EddyWarning("Strava needs your permission again.", style: .caption)
                    connectButton("Reconnect Strava")
                }
                Toggle("Upload workouts automatically", isOn: Binding(get: { autoUpload }, set: setAutoUpload))
                    .accessibilityIdentifier("stravaAutoUpload")
                Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    .foregroundStyle(.ink)
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("stravaDisconnect")
            }
            if let error = model.errorMessage, model.phase != .unavailable {
                EddyWarning(error, style: .caption)
            }
        } header: {
            EddyListHeader("Strava")
        } footer: {
            if model.phase == .disconnected || (model.phase == .connected && autoUpload) {
                Text("Finished workouts logged in Eddy go to Strava.")
            }
        }
        .confirmationDialog("Disconnect Strava?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
        } message: {
            Text("Activities already on Strava stay there.")
        }
    }

    static let unavailableText = "Strava isn't available right now."

    private func connectButton(_ title: String) -> some View {
        Button { Task { await model.connect(authenticate: authenticate) } } label: {
            HStack {
                Text(title)
                Spacer()
                if model.isWorking { ProgressView() }
            }
        }
        .disabled(model.isWorking)
        .accessibilityIdentifier("stravaConnect")
    }

    private func authenticate(_ url: URL) async throws -> URL {
        if isUITesting { return UITestStravaService.connectedCallback }
        return try await webAuthenticationSession.authenticate(
            using: url, callback: .customScheme(StravaCallback.scheme), preferredBrowserSession: .shared,
            additionalHeaderFields: [:])
    }
}
