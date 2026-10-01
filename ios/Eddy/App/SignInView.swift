import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var working = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Eddy").font(.largeTitle.bold())
            Text("Log every session. Offline first. Claude plans the rest.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email]
            } onCompletion: { result in
                Task {
                    working = true
                    await app.auth.handleAppleSignIn(result)
                    working = false
                }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)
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
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }
}
