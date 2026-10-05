import AuthenticationServices
import Foundation
import Observation

/// Response of GET /v1/me and POST /v1/auth/apple/link.
struct AccountInfo: Decodable, Equatable, Sendable {
    var userId: String
    var appleLinked: Bool
    enum CodingKeys: String, CodingKey { case userId = "user_id", appleLinked = "apple_linked" }
}

protocol AccountAPI: Sendable {
    func me() async throws -> AccountInfo
    func linkApple(identityToken: String) async throws -> AccountInfo
}

extension APIClient: AccountAPI {
    func me() async throws -> AccountInfo { try await send(Endpoints.me()) }
    func linkApple(identityToken: String) async throws -> AccountInfo {
        try await send(Endpoints.linkApple(identityToken: identityToken))
    }
}

/// Settings › "Link Sign in with Apple", for accounts created with an access key.
@MainActor
@Observable
final class AppleLinkModel {
    static let alreadyLinkedMessage = "This Apple ID is already linked to another Eddy account."

    /// nil until GET /v1/me answers.
    private(set) var appleLinked: Bool?
    private(set) var isLinking = false
    private(set) var successMessage: String?
    private(set) var errorMessage: String?

    private let api: any AccountAPI
    private let supportsSignInWithApple: Bool

    init(api: any AccountAPI, supportsSignInWithApple: Bool = AppConfig.supportsSignInWithApple) {
        self.api = api
        self.supportsSignInWithApple = supportsSignInWithApple
    }

    var showsLinkRow: Bool { supportsSignInWithApple && appleLinked == false }

    /// Failures keep the row hidden: offering to link an account we couldn't check would only confuse.
    func load() async {
        guard supportsSignInWithApple else { return }
        if let info = try? await api.me() { appleLinked = info.appleLinked }
    }

    func handleAppleAuthorization(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { errorMessage = error.localizedDescription }
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                errorMessage = "Apple did not return an identity token."
                return
            }
            await link(identityToken: token)
        }
    }

    func link(identityToken: String) async {
        isLinking = true
        defer { isLinking = false }
        successMessage = nil
        errorMessage = nil
        do {
            appleLinked = try await api.linkApple(identityToken: identityToken).appleLinked
            successMessage = "Sign in with Apple is linked. You can use it to sign in from now on."
        } catch let APIError.server(status, _, _) where status == 409 {
            errorMessage = Self.alreadyLinkedMessage
        } catch {
            errorMessage = "Couldn't link Sign in with Apple. \(APIKeysViewModel.describe(error))"
        }
    }
}
