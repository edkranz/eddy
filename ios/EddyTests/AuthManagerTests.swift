import Foundation
import Testing
@testable import Eddy

@MainActor
struct AuthManagerTests {
    let base = URL(string: "http://localhost:8787")!
    let userId = "0192a000-0000-7000-8000-00000000000a"

    @Test func devSignInStoresTokensAndSignsIn() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { request, body in
            #expect(request.url?.path == "/v1/auth/dev")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent?["apple_sub"] == "dev-user")
            return (200, tokensJSON(access: "A", refresh: "R", userId: "0192a000-0000-7000-8000-00000000000a"))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        #expect(auth.state == .signedOut)
        await auth.devSignIn()
        #expect(auth.userId?.wireString == userId)
        #expect(tokens.load()?.accessToken == "A")
        #expect(auth.lastError == nil)
    }

    @Test func appleSignInPostsIdentityToken() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { request, body in
            #expect(request.url?.path == "/v1/auth/apple")
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent?["identity_token"] == "jwt")
            #expect(sent?["email"] == "a@b.c")
            return (200, tokensJSON(access: "A", refresh: "R", userId: "0192a000-0000-7000-8000-00000000000a"))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        await auth.signInWithApple(identityToken: "jwt", email: "a@b.c")
        #expect(auth.userId != nil)
    }

    @Test func accessKeySignInPostsTheTrimmedKeyAndStoresTokens() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { request, body in
            #expect(request.url?.path == "/v1/auth/key")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent == ["api_key": "eddy_abc"])
            return (200, tokensJSON(access: "A", refresh: "R", userId: "0192a000-0000-7000-8000-00000000000a"))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        let ok = await auth.signInWithAccessKey("  eddy_abc\n")
        #expect(ok)
        #expect(auth.userId?.wireString == userId)
        #expect(tokens.load() == AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId))
        #expect(auth.lastError == nil)
    }

    @Test func rejectedAccessKeyShowsAClearError() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { _, _ in
            (401, json(["error": ["code": "unauthorized", "message": "Invalid access key"]]))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        let ok = await auth.signInWithAccessKey("eddy_wrong")
        #expect(!ok)
        #expect(auth.state == .signedOut)
        #expect(tokens.load() == nil)
        #expect(auth.lastError == AuthManager.invalidAccessKeyMessage)
    }

    @Test func blankAccessKeyIsNotSent() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { _, _ in
            Issue.record("no request expected")
            return (500, Data())
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        #expect(await auth.signInWithAccessKey("   ") == false)
        #expect(auth.lastError != nil)
    }

    @Test func failedSignInReportsErrorAndStaysSignedOut() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { _, _ in (404, json(["error": ["code": "not_found", "message": "Not Found"]])) }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        await auth.devSignIn()
        #expect(auth.state == .signedOut)
        #expect(auth.lastError != nil)
    }

    @Test func restoresSessionFromStoreAndSignsOut() {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId))
        let auth = AuthManager(api: APIClient(baseURL: base, tokens: tokens), tokens: tokens)
        #expect(auth.userId?.wireString == userId)
        auth.signOut()
        #expect(auth.state == .signedOut)
        #expect(tokens.load() == nil)
    }

    @Test func sessionExpiredSignsOutWithMessage() {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId))
        let auth = AuthManager(api: APIClient(baseURL: base, tokens: tokens), tokens: tokens)
        auth.sessionExpired()
        #expect(auth.state == .signedOut)
        #expect(auth.lastError?.contains("expired") == true)
    }

    @Test func keychainStoreRoundTrips() {
        let store = KeychainTokenStore(service: "au.eddy.app.tests.\(UUID().uuidString)")
        #expect(store.load() == nil)
        let t = AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId)
        store.save(t)
        #expect(store.load() == t)
        store.save(AuthTokens(accessToken: "B", refreshToken: "R2", expiresIn: 900, userId: userId))
        #expect(store.load()?.accessToken == "B")
        store.clear()
        #expect(store.load() == nil)
    }
}
