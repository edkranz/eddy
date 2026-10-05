import SwiftUI

/// Shown once after sign-in on a device with Apple Health (M6).
struct HealthOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HealthDefaults.onboardingDismissed) private var dismissed = false

    var body: some View {
        let health = app.health!
        VStack(spacing: 20) {
            Image(systemName: "heart.text.square.fill")
                .font(.system(size: 64))
                .foregroundStyle(.red)
            Text("Connect Apple Health")
                .font(.title2.bold())
            Text("Add runs and rides to your recovery map, and save your sessions to Health.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let error = health.lastError {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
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
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(health.isAuthorizing)
            .accessibilityIdentifier("onboardingConnectHealth")
            Button("Not now") {
                dismissed = true
                dismiss()
            }
            .disabled(health.isAuthorizing)
        }
        .padding(24)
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
