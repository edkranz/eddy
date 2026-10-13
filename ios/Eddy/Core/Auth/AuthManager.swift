import AuthenticationServices
import Foundation
import Observation

/// Owns the signed-in state. Tokens live in a TokenStore (Keychain in the app).
@MainActor
@Observable
final class AuthManager {
    enum State: Equatable {
        case signedOut
        case signedIn(userId: UUID)
    }

    private(set) var state: State
    private(set) var lastError: String?
    private let api: any AuthAPI
    private let tokens: any TokenStore

    init(api: any AuthAPI, tokens: any TokenStore) {
        self.api = api
        self.tokens = tokens
        if let stored = tokens.load(), let id = UUID(uuidString: stored.userId) {
            state = .signedIn(userId: id)
        } else {
            state = .signedOut
        }
    }

    var userId: UUID? {
        if case .signedIn(let id) = state { return id }
        return nil
    }

    /// Handles the result of `SignInWithAppleButton`.
    func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { lastError = error.localizedDescription }
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                lastError = "Apple did not return an identity token."
                return
            }
            await signInWithApple(identityToken: token, email: credential.email)
        }
    }

    func signInWithApple(identityToken: String, email: String?) async {
        await complete { try await self.api.signInWithApple(identityToken: identityToken, email: email) }
    }

    static let invalidAccessKeyMessage = "Key not accepted. Check it's complete and not revoked."

    /// Signs in with an `eddy_` access key (POST /v1/auth/key), for builds without Sign in with Apple.
    /// Returns true when signed in.
    @discardableResult
    func signInWithAccessKey(_ rawKey: String) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            lastError = "Paste your access key first."
            return false
        }
        await complete(rejected: Self.invalidAccessKeyMessage) { try await self.api.signInWithAccessKey(key) }
        return userId != nil
    }

    /// Debug builds only: POST /v1/auth/dev (the backend returns 404 unless DEV_AUTH=1).
    func devSignIn(appleSub: String = "dev-user") async {
        await complete { try await self.api.devSignIn(appleSub: appleSub) }
    }

    func clearError() { lastError = nil }

    func signOut() {
        Breadcrumbs.add(.account, "Signed out")
        tokens.clear()
        state = .signedOut
    }

    /// Called by APIClient when a refresh fails: the session is gone.
    func sessionExpired() {
        Breadcrumbs.add(.account, "Session expired")
        tokens.clear()
        state = .signedOut
        lastError = "Session expired. Sign in again."
    }

    /// `rejected` replaces the error text when the server answers 401.
    private func complete(rejected: String? = nil, _ call: () async throws -> AuthTokens) async {
        do {
            let t = try await call()
            guard let id = UUID(uuidString: t.userId) else {
                lastError = "The server returned an invalid user id."
                return
            }
            tokens.save(t)
            lastError = nil
            state = .signedIn(userId: id)
            Breadcrumbs.add(.account, "Signed in")
        } catch let APIError.server(status, _, _) where status == 401 && rejected != nil {
            lastError = rejected
        } catch {
            lastError = String(describing: error)
        }
    }
}
