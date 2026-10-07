import Foundation

/// REST client for /v1. Adds the bearer token, refreshes once on 401 (coalescing
/// concurrent refreshes), retries the original request, and maps errors to APIError.
actor APIClient {
    let baseURL: URL
    private let session: URLSession
    private let tokens: any TokenStore
    private let onSessionExpired: @Sendable () async -> Void
    private var refreshTask: Task<AuthTokens, Error>?

    /// The API's own session (one connection pool, reused across requests over HTTP/2). Tuned for battery:
    /// - no URL cache: no API response is ever read back from one (most are `no-store`; sync pages, the reference
    ///   delta and photos have the app's own stores), so the session skips the cache lookup and any disk write;
    /// - a 30 s idle timeout (60 s by default): a stalled request in the background gives up sooner instead of keeping
    ///   the radio and the background-task assertion up; a slow but moving upload is not affected;
    /// - no waiting for connectivity: offline fails at once, and the next refresh retries.
    static let defaultSession: URLSession = URLSession(configuration: defaultConfiguration)

    static var defaultConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return configuration
    }

    init(baseURL: URL, session: URLSession = APIClient.defaultSession, tokens: any TokenStore,
         onSessionExpired: @escaping @Sendable () async -> Void = {}) {
        self.baseURL = baseURL
        self.session = session
        self.tokens = tokens
        self.onSessionExpired = onSessionExpired
    }

    /// Sends a request and decodes a JSON response.
    func send<T: Decodable & Sendable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let data = try await sendData(endpoint)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// Sends a request and returns the raw body of a 2xx response.
    func sendData(_ endpoint: Endpoint) async throws -> Data {
        guard endpoint.requiresAuth else {
            let (data, status) = try await perform(endpoint, accessToken: nil)
            return try check(data, status: status)
        }
        let (data, response) = try await authorized { self.request(for: endpoint, accessToken: $0) }
        return try check(data, status: response.statusCode)
    }

    /// Sends a hand-built request (multipart upload, binary or CSV download) with the bearer token, refreshing
    /// once on 401 exactly like typed calls. Returns the response whatever its status; the caller interprets it.
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await authorized { token in
            var r = request
            if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            return r
        }
    }

    /// Runs `build(accessToken)`; on 401 refreshes once and retries with the new token.
    private func authorized(_ build: (String?) -> URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await transport(build(tokens.load()?.accessToken))
        guard response.statusCode == 401 else { return (data, response) }
        let fresh: AuthTokens
        do {
            fresh = try await refreshedTokens()
        } catch let error as APIError where Self.sessionIsDead(error) {
            tokens.clear()
            await onSessionExpired()
            throw APIError.unauthorized
        }
        // Anything else (offline, timeout, lost or garbled response, 5xx) keeps the session so a
        // later refresh can still succeed.
        let (retryData, retryResponse) = try await transport(build(fresh.accessToken))
        if retryResponse.statusCode == 401 {
            tokens.clear()
            await onSessionExpired()
            throw APIError.unauthorized
        }
        return (retryData, retryResponse)
    }

    /// Only an explicit rejection of the refresh token (401, or an OAuth-style `invalid_grant`), or having
    /// no refresh token at all, means the user must sign in again.
    static func sessionIsDead(_ error: APIError) -> Bool {
        switch error {
        case .unauthorized: true
        case .server(let status, let code, _): status == 401 || code == "invalid_grant"
        case .transport, .decoding: false
        }
    }

    // MARK: - Private

    private func refreshedTokens() async throws -> AuthTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken = tokens.load()?.refreshToken else { throw APIError.unauthorized }
        let task = Task { () throws -> AuthTokens in
            let (data, status) = try await self.perform(Endpoints.authRefresh(refreshToken: refreshToken), accessToken: nil)
            let body = try self.check(data, status: status)
            let fresh: AuthTokens
            do {
                fresh = try JSONDecoder().decode(AuthTokens.self, from: body)
            } catch {
                throw APIError.decoding(String(describing: error))
            }
            self.tokens.save(fresh)
            return fresh
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func perform(_ endpoint: Endpoint, accessToken: String?) async throws -> (Data, Int) {
        let (data, response) = try await transport(request(for: endpoint, accessToken: accessToken))
        return (data, response.statusCode)
    }

    private nonisolated func request(for endpoint: Endpoint, accessToken: String?) -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: endpoint.path), resolvingAgainstBaseURL: false)!
        if !endpoint.query.isEmpty { components.queryItems = endpoint.query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType = endpoint.contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func transport(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private nonisolated func check(_ data: Data, status: Int) throws -> Data {
        if (200..<300).contains(status) { return data }
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
            throw APIError.server(status: status, code: body.error.code, message: body.error.message)
        }
        throw APIError.server(status: status, code: "http_\(status)", message: HTTPURLResponse.localizedString(forStatusCode: status))
    }
}

// MARK: - Typed calls used by features

/// The sync transport, abstracted so SyncEngine tests can fake the server.
protocol SyncAPI: Sendable {
    func sync(_ request: SyncRequest) async throws -> SyncResponse
}

protocol ReferenceAPI: Sendable {
    func reference(since: Int) async throws -> ReferencePayload
}

protocol SubstitutesAPI: Sendable {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO]
}

protocol HevyImportAPI: Sendable {
    func hevyPreview(csv: Data) async throws -> HevyPreview
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult
}

protocol AuthAPI: Sendable {
    func signInWithApple(identityToken: String, email: String?) async throws -> AuthTokens
    func signInWithAccessKey(_ apiKey: String) async throws -> AuthTokens
    func devSignIn(appleSub: String) async throws -> AuthTokens
}

extension APIClient: SyncAPI, ReferenceAPI, SubstitutesAPI, HevyImportAPI, AuthAPI {
    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        try await send(Endpoints.sync(request))
    }
    func reference(since: Int) async throws -> ReferencePayload {
        try await send(Endpoints.reference(since: since))
    }
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] {
        try await send(Endpoints.substitutes(exerciseId: exerciseId, profileId: profileId), as: SubstitutesResponse.self).substitutes
    }
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        try await send(Endpoints.hevyPreview(csv: csv))
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult {
        try await send(Endpoints.hevyCommit(body))
    }
    func signInWithApple(identityToken: String, email: String?) async throws -> AuthTokens {
        try await send(Endpoints.authApple(identityToken: identityToken, email: email))
    }
    func signInWithAccessKey(_ apiKey: String) async throws -> AuthTokens {
        try await send(Endpoints.authKey(apiKey: apiKey))
    }
    func devSignIn(appleSub: String) async throws -> AuthTokens {
        try await send(Endpoints.authDev(appleSub: appleSub))
    }
}
