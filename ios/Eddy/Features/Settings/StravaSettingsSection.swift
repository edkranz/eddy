import AuthenticationServices
import SwiftUI

/// Settings › Strava: connect, the auto-upload switch (synced in `preferences.strava_auto_upload`), the visibility of
/// each kind (`preferences.strava_visibility`, #27 - Strava visibility per type) and disconnect.
struct StravaSettingsSection: View {
    let model: StravaSettingsModel
    let autoUpload: Bool
    let setAutoUpload: (Bool) -> Void
    let visibility: (StravaKind) -> StravaVisibility
    let setVisibility: (StravaVisibility, StravaKind) -> Void
    /// UI-test runs answer the connect without a browser.
    var isUITesting = false
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var confirmDisconnect = false

    var body: some View {
        EddyListSection("Strava") {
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
                if autoUpload {
                    ForEach(StravaKind.allCases) { kind in
                        Picker(kind.title, selection: Binding(get: { visibility(kind) }, set: { setVisibility($0, kind) })) {
                            ForEach(StravaVisibility.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("stravaVisibility-\(kind.rawValue)")
                    }
                }
                Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    .foregroundStyle(.ink)
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("stravaDisconnect")
            }
            if let error = model.errorMessage, model.phase != .unavailable {
                EddyWarning(error, style: .caption)
            }
        } footer: {
            if model.phase == .disconnected {
                Text("Finished workouts and GTG days logged in Eddy go to Strava with their sets.")
            } else if model.phase == .connected && autoUpload {
                Text(Self.visibilityFooter)
            }
        }
        .confirmationDialog("Disconnect Strava?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
        } message: {
            Text("Activities already on Strava stay there.")
        }
    }

    static let unavailableText = "Strava isn't available right now."
    static let visibilityFooter = """
        Finished workouts and GTG days go to Strava with their sets. Hidden ones stay on your Strava profile, out of \
        followers' feeds. To keep them private, set your activities to Only Me in Strava's privacy settings: Eddy's \
        uploads follow it.
        """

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
