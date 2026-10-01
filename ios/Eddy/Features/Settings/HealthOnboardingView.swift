import SwiftUI

/// Shown once after sign-in on a device with Apple Health (M6).
struct HealthOnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HealthDefaults.onboardingDismissed) private var dismissed = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "heart.text.square.fill")
                .font(.system(size: 64))
                .foregroundStyle(.red)
            Text("Connect Apple Health")
                .font(.title2.bold())
            Text("Eddy reads your runs, rides and walks so your recovery map includes them. It also saves the sessions you log here to Health.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    await app.health.requestAuthorization()
                    dismissed = true
                    dismiss()
                }
            } label: {
                Text("Connect").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button("Not now") {
                dismissed = true
                dismiss()
            }
        }
        .padding(24)
        .presentationDetents([.medium])
    }
}
