import Foundation
import Testing
@testable import Eddy

struct APIClientTests {
    let base = URL(string: "http://localhost:8787")!

    /// Battery: the app's API session gives up on a stalled request after 30 s, never waits for connectivity, and
    /// keeps no URL cache or cookies.
    @Test func theDefaultSessionIsTunedForTheBackground() {
        let configuration = APIClient.defaultSession.configuration
        #expect(configuration.timeoutIntervalForRequest == 30)
        #expect(configuration.waitsForConnectivity == false)
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuration.httpCookieStorage == nil)
    }

    @Test func sendsBearerTokenAndDecodes() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let session = MockURLProtocol.session { request, _ in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer A1")
            #expect(request.url?.absoluteString == "http://localhost:8787/v1/reference?since=3")
            return (200, json(["version": 4]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        let payload = try await client.reference(since: 3)
        #expect(payload.version == 4)
        #expect(payload.exercises == nil)
    }

    @Test func refreshesOnceOn401AndRetries() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, body in
            let path = request.url!.path
            calls.mutate { $0.append("\(path) \(request.value(forHTTPHeaderField: "Authorization") ?? "-")") }
            if path == "/v1/auth/refresh" {
                let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
                #expect(sent?["refresh_token"] == "R1")
                return (200, tokensJSON(access: "new", refresh: "R2"))
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer old" {
                return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
            }
            return (200, json(["cursor": 5, "has_more": false, "changes": [], "rejected": []]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        let response = try await client.sync(SyncRequest(cursor: 0, changes: []))
        #expect(response.cursor == 5)
        #expect(calls.value == ["/v1/sync Bearer old", "/v1/auth/refresh -", "/v1/sync Bearer new"])
        #expect(tokens.load()?.refreshToken == "R2")
    }

    /// The raw-request seam (photos, CSV export) gets the same bearer token and refresh-once-on-401 as typed calls,
    /// and hands back non-2xx responses for the caller to interpret.
    @Test func authorizedTransportAttachesTokenRefreshesOn401AndReturnsRawResponses() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, _ in
            let path = request.url!.path
            calls.mutate { $0.append("\(path) \(request.value(forHTTPHeaderField: "Authorization") ?? "-")") }
            if path == "/v1/auth/refresh" { return (200, tokensJSON(access: "new", refresh: "R2")) }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer old" {
                return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
            }
            return path.hasSuffix("/missing") ? (404, Data()) : (200, Data([7, 7]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        let transport: any AuthorizedTransport = client
        #expect(transport.baseURL == base)

        let (data, response) = try await transport.data(for: URLRequest(url: base.appending(path: "v1/photos/abc")))
        #expect(response.statusCode == 200)
        #expect(data == Data([7, 7]))
        #expect(calls.value == ["/v1/photos/abc Bearer old", "/v1/auth/refresh -", "/v1/photos/abc Bearer new"])

        let (_, missing) = try await transport.data(for: URLRequest(url: base.appending(path: "v1/photos/missing")))
        #expect(missing.statusCode == 404)
    }

    @Test func deadRefreshSignsOut() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let expired = Locked(false)
        let session = MockURLProtocol.session { _, _ in
            (401, json(["error": ["code": "unauthorized", "message": "nope"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens,
                               onSessionExpired: { expired.mutate { $0 = true } })
        await #expect(throws: APIError.unauthorized) { try await client.sync(SyncRequest(cursor: 0, changes: [])) }
        #expect(tokens.load() == nil)
        #expect(expired.value)
    }

    @Test func offlineRefreshKeepsSession() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let session = MockURLProtocol.session { request, _ in
            if request.url!.path == "/v1/auth/refresh" { throw URLError(.notConnectedToInternet) }
            return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        do {
            _ = try await client.sync(SyncRequest(cursor: 0, changes: []))
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error.isOffline)
        }
        #expect(tokens.load()?.refreshToken == "R1")
    }

    /// Only an explicit rejection of the refresh token ends the session. A lost or garbled response, a
    /// timeout, a 5xx or rate limit must keep the tokens so a later refresh can still succeed.
    @Test(arguments: [
        RefreshOutcome.failure(URLError(.timedOut)),
        .failure(URLError(.networkConnectionLost)),
        .response(200, Data("<html>captive portal</html>".utf8)),
        .response(200, Data(#"{"access_token":"#.utf8)),
        .response(500, json(["error": ["code": "internal", "message": "boom"]])),
        .response(503, Data()),
        .response(429, json(["error": ["code": "rate_limited", "message": "slow down"]])),
        .response(403, json(["error": ["code": "forbidden", "message": "proxy"]])),
        .response(400, json(["error": ["code": "bad_request", "message": "Invalid JSON body"]])),
    ])
    func refreshFailureThatIsNotARejectionKeepsSession(_ outcome: RefreshOutcome) async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let expired = Locked(false)
        let session = MockURLProtocol.session { request, _ in
            if request.url!.path == "/v1/auth/refresh" {
                switch outcome {
                case .failure(let error): throw error
                case .response(let status, let body): return (status, body)
                }
            }
            return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens,
                               onSessionExpired: { expired.mutate { $0 = true } })
        do {
            _ = try await client.sync(SyncRequest(cursor: 0, changes: []))
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error != .unauthorized)
        }
        #expect(tokens.load()?.refreshToken == "R1")
        #expect(!expired.value)
    }

    @Test(arguments: [
        (401, "unauthorized"),
        (400, "invalid_grant"),
    ])
    func explicitRefreshRejectionSignsOut(status: Int, code: String) async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let expired = Locked(false)
        let session = MockURLProtocol.session { request, _ in
            if request.url!.path == "/v1/auth/refresh" {
                return (status, json(["error": ["code": code, "message": "Invalid refresh token"]]))
            }
            return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens,
                               onSessionExpired: { expired.mutate { $0 = true } })
        await #expect(throws: APIError.unauthorized) { try await client.sync(SyncRequest(cursor: 0, changes: [])) }
        #expect(tokens.load() == nil)
        #expect(expired.value)
    }

    @Test func mapsServerErrorShape() async throws {
        let session = MockURLProtocol.session { _, _ in
            (404, json(["error": ["code": "not_found", "message": "exercise 'x' not found"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: InMemoryTokenStore())
        await #expect(throws: APIError.server(status: 404, code: "not_found", message: "exercise 'x' not found")) {
            try await client.substitutes(exerciseId: "x", profileId: nil)
        }
    }

    @Test func postsCSVForHevyPreview() async throws {
        let session = MockURLProtocol.session { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "text/csv")
            #expect(String(data: body ?? Data(), encoding: .utf8) == "title,start_time\n")
            return (200, json(["import_id": "imp1", "workouts": 2, "sets": 30,
                               "unmatched": [["hevy_name": "Chest Fly (Band)",
                                              "suggestions": [["exercise_id": "band-fly", "name": "Band Fly", "score": 0.8]]]]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: InMemoryTokenStore())
        let preview = try await client.hevyPreview(csv: Data("title,start_time\n".utf8))
        #expect(preview.importId == "imp1")
        #expect(preview.unmatched.first?.suggestions.first?.exerciseId == "band-fly")
    }

    @Test func syncBodyIsSnakeCase() throws {
        let request = SyncRequest(cursor: 7, changes: [SyncChange(table: "routine_folders", row: ["id": .string("f"), "sort": .number(1)])])
        let text = String(data: Endpoints.sync(request).body!, encoding: .utf8)!
        #expect(text.contains(#""cursor":7"#))
        #expect(text.contains(#""table":"routine_folders""#))
        let decoded = try JSONDecoder().decode(SyncResponse.self, from: json(["cursor": 9, "has_more": true, "changes": [], "rejected": [["table": "sets", "id": "s1", "reason": "forbidden"]]]))
        #expect(decoded.hasMore)
        #expect(decoded.rejected.first?.reason == "forbidden")
    }
}

enum RefreshOutcome: Sendable, CustomTestStringConvertible {
    case failure(URLError)
    case response(Int, Data)

    var testDescription: String {
        switch self {
        case .failure(let e): "URLError \(e.code.rawValue)"
        case .response(let status, let body): "HTTP \(status) \(String(decoding: body.prefix(30), as: UTF8.self))"
        }
    }
}
