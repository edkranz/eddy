import SwiftUI

/// Shown once after sign-in on a device with Apple Health (M6).
struct HealthOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HealthDefaults.onboardingDismissed) private var dismissed = false

    var body: some View {
        let health = app.health!
        VStack(spacing: 20) {
            Image(systemName: "heart.text.square")
                .font(.eddyIcon(size: 48, weight: .light))
                .foregroundStyle(.ink)
            Text("Connect Apple Health")
                .eddyText(.title)
            Text("Add runs and rides to your recovery map, and save your sessions to Health.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink2)
            if let error = health.lastError {
                EddyWarning(error, style: .caption).multilineTextAlignment(.center)
            }
            Button {
                // Not tied to the sheet: the import keeps running after it closes.
                Task { await health.requestAuthorization() }
            } label: {
                Group {
                    if health.isAuthorizing { ProgressView() } else { Text("Connect") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.eddy(.primary, fullWidth: true))
            .disabled(health.isAuthorizing)
            .accessibilityIdentifier("onboardingConnectHealth")
            EddyButton("Not now", kind: .secondary) {
                dismissed = true
                dismiss()
            }
            .disabled(health.isAuthorizing)
        }
        .padding(24)
        .presentationBackground(.paper)
        .presentationDetents([.medium])
        .interactiveDismissDisabled(health.isAuthorizing)
        // Close as soon as access is granted; the first import continues in the background.
        .onChange(of: health.hasRequestedAuthorization) { _, connected in
            guard connected else { return }
            dismissed = true
            dismiss()
        }
    }
}
