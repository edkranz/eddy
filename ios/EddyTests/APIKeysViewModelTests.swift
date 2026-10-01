import Foundation
import Testing
@testable import Eddy

actor MockAPIKeysService: APIKeysService {
    var keys: [APIKeySummary] = []
    var failNextCall = false
    private(set) var revokedIds: [String] = []

    func setFailNextCall(_ value: Bool) { failNextCall = value }

    private func maybeFail() throws {
        if failNextCall { failNextCall = false; throw URLError(.notConnectedToInternet) }
    }

    func list() async throws -> [APIKeySummary] { try maybeFail(); return keys }

    func create(name: String) async throws -> CreatedAPIKey {
        try maybeFail()
        let id = "key-\(keys.count + 1)"
        keys.insert(APIKeySummary(id: id, name: name, prefix: "eddy_AbCdEfG", createdAt: "2026-10-01T00:00:00.000Z", lastUsedAt: nil, revokedAt: nil), at: 0)
        return CreatedAPIKey(id: id, name: name, prefix: "eddy_AbCdEfG", key: "eddy_AbCdEfG\(String(repeating: "x", count: 36))", createdAt: "2026-10-01T00:00:00.000Z")
    }

    func revoke(id: String) async throws {
        try maybeFail()
        revokedIds.append(id)
        keys = keys.map { $0.id == id ? APIKeySummary(id: $0.id, name: $0.name, prefix: $0.prefix, createdAt: $0.createdAt, lastUsedAt: $0.lastUsedAt, revokedAt: "2026-10-02T00:00:00.000Z") : $0 }
    }
}

@MainActor
struct APIKeysViewModelTests {
    @Test func createsAKeyAndShowsItOnce() async {
        let service = MockAPIKeysService()
        let model = APIKeysViewModel(service: service)
        await model.create(name: "  Claude Code  ")
        #expect(model.newKey?.name == "Claude Code")
        #expect(model.newKey?.key.hasPrefix("eddy_") == true)
        #expect(model.activeKeys.map(\.name) == ["Claude Code"])
        model.dismissNewKey()
        #expect(model.newKey == nil)
    }

    @Test func rejectsBlankNames() async {
        let model = APIKeysViewModel(service: MockAPIKeysService())
        await model.create(name: "   ")
        #expect(model.newKey == nil)
        #expect(model.errorMessage?.contains("name") == true)
    }

    @Test func revokingMovesTheKeyToRevoked() async throws {
        let service = MockAPIKeysService()
        let model = APIKeysViewModel(service: service)
        await model.create(name: "Routine")
        let key = try #require(model.activeKeys.first)
        await model.revoke(key)
        #expect(model.activeKeys.isEmpty)
        #expect(model.revokedKeys.map(\.id) == [key.id])
        #expect(await service.revokedIds == [key.id])
    }

    @Test func surfacesLoadErrors() async {
        let service = MockAPIKeysService()
        await service.setFailNextCall(true)
        let model = APIKeysViewModel(service: service)
        await model.load()
        #expect(model.errorMessage?.hasPrefix("Couldn't load API keys.") == true)
        #expect(model.isLoading == false)
    }

    @Test func decodesServerJSON() throws {
        let json = #"{"api_keys":[{"id":"k1","name":"CLI","prefix":"eddy_AbCdEfG","created_at":"2026-10-01T00:00:00.000Z","last_used_at":null,"revoked_at":null}]}"#
        let decoded = try JSONDecoder().decode(APIKeyListResponse.self, from: Data(json.utf8))
        #expect(decoded.apiKeys.first?.isRevoked == false)
        let created = try JSONDecoder().decode(CreatedAPIKey.self, from: Data(#"{"id":"k1","name":"CLI","prefix":"eddy_AbCdEfG","key":"eddy_secret","created_at":"2026-10-01T00:00:00.000Z","last_used_at":null,"revoked_at":null}"#.utf8))
        #expect(created.key == "eddy_secret")
    }

    @Test func liveServiceCallsTheApiKeyEndpoints() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, body in
            calls.mutate { $0.append("\(request.httpMethod ?? "") \(request.url!.path) \(String(decoding: body ?? Data(), as: UTF8.self))") }
            switch request.httpMethod {
            case "POST":
                return (201, Data(#"{"id":"k1","name":"CLI","prefix":"eddy_AbCdEfG","key":"eddy_secret","created_at":"2026-10-01T00:00:00.000Z"}"#.utf8))
            case "DELETE":
                return (204, Data())
            default:
                return (200, Data(#"{"api_keys":[]}"#.utf8))
            }
        }
        let service = LiveAPIKeysService(client: APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens))
        #expect(try await service.list().isEmpty)
        #expect(try await service.create(name: "CLI").key == "eddy_secret")
        try await service.revoke(id: "k1")
        #expect(calls.value == ["GET /v1/api-keys ", #"POST /v1/api-keys {"name":"CLI"}"#, "DELETE /v1/api-keys/k1 "])
    }

    @Test func showsTheServerMessage() {
        #expect(APIKeysViewModel.describe(APIError.server(status: 400, code: "bad_request", message: "name must be 1-60 characters")) == "name must be 1-60 characters")
    }
}

