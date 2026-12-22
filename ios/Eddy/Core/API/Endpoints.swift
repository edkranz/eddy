import Foundation

/// A single REST call. Paths are relative to the base URL and include `/v1`.
struct Endpoint: Sendable {
    enum Method: String, Sendable { case get = "GET", post = "POST", delete = "DELETE" }
    var method: Method
    var path: String
    var query: [URLQueryItem] = []
    var body: Data?
    var contentType: String?
    var requiresAuth: Bool = true
}

enum Endpoints {
    private static func json<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func authApple(identityToken: String, email: String?) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/apple",
                 body: json(AppleSignInBody(identityToken: identityToken, email: email)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func authKey(apiKey: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/key", body: json(AccessKeySignInBody(apiKey: apiKey)),
                 contentType: "application/json", requiresAuth: false)
    }

    /// GET /v1/me: the signed-in account and whether Sign in with Apple is linked.
    static func me() -> Endpoint {
        Endpoint(method: .get, path: "/v1/me")
    }

    /// POST /v1/auth/apple/link: links Sign in with Apple to an account created with an access key.
    static func linkApple(identityToken: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/apple/link",
                 body: json(AppleSignInBody(identityToken: identityToken, email: nil)), contentType: "application/json")
    }

    static func authDev(appleSub: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/dev", body: json(DevSignInBody(appleSub: appleSub)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func authRefresh(refreshToken: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/refresh", body: json(RefreshBody(refreshToken: refreshToken)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func sync(_ request: SyncRequest) -> Endpoint {
        Endpoint(method: .post, path: "/v1/sync", body: json(request), contentType: "application/json")
    }

    static func reference(since: Int) -> Endpoint {
        Endpoint(method: .get, path: "/v1/reference", query: [URLQueryItem(name: "since", value: String(since))])
    }

    /// GET /v1/api-keys (M4): the user's MCP API keys, never their secrets.
    static func apiKeys() -> Endpoint {
        Endpoint(method: .get, path: "/v1/api-keys")
    }

    /// POST /v1/api-keys (M4): the response holds the plaintext key, shown once.
    static func createAPIKey(name: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/api-keys", body: json(["name": name]), contentType: "application/json")
    }

    /// GET /v1/agent-setup: how to connect an agent (public, the same content as the `/docs/mcp` page).
    static func agentSetup() -> Endpoint {
        Endpoint(method: .get, path: "/v1/agent-setup", requiresAuth: false)
    }

    /// DELETE /v1/api-keys/:id (M4).
    static func revokeAPIKey(id: String) -> Endpoint {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return Endpoint(method: .delete, path: "/v1/api-keys/\(encoded)")
    }

    /// GET /v1/training-state (M3): the server-computed recovery, volume and next targets.
    static func trainingState() -> Endpoint {
        Endpoint(method: .get, path: TrainingStateStore.path)
    }

    /// GET /v1/training-state/history: the stored nightly recovery snapshots, newest first.
    static func trainingStateHistory(limit: Int = RecoveryHistoryStore.limit) -> Endpoint {
        Endpoint(method: .get, path: "\(TrainingStateStore.path)/history",
                 query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    /// GET /v1/skills/:id/progress (M5): the server engine's progress on one skill ladder.
    static func skillProgress(skillId: String) -> Endpoint {
        let encoded = skillId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? skillId
        return Endpoint(method: .get, path: "/v1/skills/\(encoded)/progress")
    }

    static func substitutes(exerciseId: String, profileId: UUID?) -> Endpoint {
        let encoded = exerciseId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? exerciseId
        var q: [URLQueryItem] = []
        if let profileId { q.append(URLQueryItem(name: "profile", value: profileId.wireString)) }
        return Endpoint(method: .get, path: "/v1/exercises/\(encoded)/substitutes", query: q)
    }

    /// GET /v1/strava: the Strava connection. `refresh` skips the server's short cache (after the connect callback).
    static func stravaStatus(refresh: Bool) -> Endpoint {
        Endpoint(method: .get, path: "/v1/strava", query: refresh ? [URLQueryItem(name: "refresh", value: "1")] : [])
    }

    /// POST /v1/strava/connect: a one-time Strava consent URL from the gateway.
    static func stravaConnect() -> Endpoint {
        Endpoint(method: .post, path: "/v1/strava/connect")
    }

    /// DELETE /v1/strava/link: disconnects Strava.
    static func stravaDisconnect() -> Endpoint {
        Endpoint(method: .delete, path: "/v1/strava/link")
    }

    /// GET /v1/coach: the coach's weekly schedule, limitations, open tasks and notes (read-only in the app).
    static func coach() -> Endpoint {
        Endpoint(method: .get, path: "/v1/coach")
    }

    /// POST /v1/coach/limitations/:id/check-in: the athlete's answer to "how is it going?".
    static func limitationCheckIn(id: String, status: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/coach/limitations/\(id)/check-in",
                 body: json(LimitationCheckInBody(status: status)), contentType: "application/json")
    }

    static func hevyPreview(csv: Data) -> Endpoint {
        Endpoint(method: .post, path: "/v1/import/hevy/preview", body: csv, contentType: "text/csv")
    }

    static func hevyCommit(_ body: HevyCommitBody) -> Endpoint {
        Endpoint(method: .post, path: "/v1/import/hevy/commit", body: json(body), contentType: "application/json")
    }
}
