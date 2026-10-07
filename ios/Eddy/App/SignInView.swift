import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var working = false
    @State private var enteringKey = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.eddyIcon(size: 56, weight: .light))
                .foregroundStyle(.ink)
            Text("Eddy").font(.eddy(.display, weight: .bold))
            Text("Log every session. Offline first. Your agent plans the rest.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink2)
            Spacer()
            if AppConfig.supportsSignInWithApple {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.email]
                } onCompletion: { result in
                    Task {
                        working = true
                        await app.auth.handleAppleSignIn(result)
                        working = false
                    }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 50)
                Button("Sign in with access key") { enteringKey = true }
                    .accessibilityIdentifier("accessKeySignIn")
            } else {
                // Free-signing builds (FREE_SIGNING) have no Sign in with Apple entitlement.
                EddyButton("Sign in with access key") { enteringKey = true }
                    .accessibilityIdentifier("accessKeySignIn")
            }
            #if DEBUG
            if AppConfig.showsDevSignIn {
                Button("Dev sign-in") {
                    Task {
                        working = true
                        await app.auth.devSignIn()
                        working = false
                    }
                }
                .accessibilityIdentifier("devSignIn")
            }
            #endif
            if working { ProgressView() }
            if let error = app.auth.lastError {
                EddyWarning(error, style: .caption).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.paper)
        .sheet(isPresented: $enteringKey) { AccessKeySignInSheet().presentationBackground(.paper) }
    }
}

/// Paste an `eddy_` access key (created in Settings › API keys, or by `pnpm bootstrap-owner`).
struct AccessKeySignInSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    SecureField("eddy_…", text: $key)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("accessKeyField")
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { key = first }
                    }
                } footer: {
                    Text("From Settings › API keys on another device, or the bootstrap-owner script.")
                }
                if let error = app.auth.lastError {
                    // In a section, so the row sits on paper like the others.
                    EddyListSection {
                        EddyWarning(error, style: .caption)
                            .accessibilityIdentifier("accessKeyError")
                    }
                }
            }
            .eddyForm()
            .onAppear { app.auth.clearError() }
            .navigationTitle("Access key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Sign in") {
                            Task {
                                working = true
                                let ok = await app.auth.signInWithAccessKey(key)
                                working = false
                                if ok {
                                    key = ""
                                    dismiss()
                                }
                            }
                        }
                            .eddyBarKey(.primary)
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("accessKeySubmit")
                    }
                }
                .eddyBarKeys()
            }
        }
    }
}
