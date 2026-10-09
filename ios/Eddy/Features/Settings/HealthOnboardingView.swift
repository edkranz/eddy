import SwiftUI

/// Shown once after sign-in on a device with Apple Health (M6).
struct HealthOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HealthDefaults.onboardingDismissed) private var dismissed = false

    var body: some View {
        let health = app.health!
        EddyPromptSheet(systemImage: "heart.text.square", title: "Connect Apple Health",
                        message: "Add runs and rides to your recovery map, and save your sessions to Health.") {
            if let error = health.lastError {
                EddyWarning(error, style: .caption).multilineTextAlignment(.center)
            }
        } actions: {
            // Not tied to the sheet: the import keeps running after it closes.
            EddyButton("Connect", isWorking: health.isAuthorizing) { Task { await health.requestAuthorization() } }
                .accessibilityIdentifier("onboardingConnectHealth")
            EddyButton("Not now", kind: .secondary) {
                dismissed = true
                dismiss()
            }
            .disabled(health.isAuthorizing)
        }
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
