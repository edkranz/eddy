import Foundation

struct APIKeySummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let prefix: String
    let createdAt: String
    let lastUsedAt: String?
    let revokedAt: String?

    var isRevoked: Bool { revokedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, name, prefix
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case revokedAt = "revoked_at"
    }
}

/// Returned once by POST /v1/api-keys. `key` is never shown again.
struct CreatedAPIKey: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let prefix: String
    let key: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, prefix, key
        case createdAt = "created_at"
    }
}

struct APIKeyListResponse: Decodable, Sendable {
    let apiKeys: [APIKeySummary]
    enum CodingKeys: String, CodingKey { case apiKeys = "api_keys" }
}

protocol APIKeysService: Sendable {
    func list() async throws -> [APIKeySummary]
    func create(name: String) async throws -> CreatedAPIKey
    func revoke(id: String) async throws
}

/// Talks to /v1/api-keys through M1's APIClient (bearer token, refresh once on 401).
struct LiveAPIKeysService: APIKeysService {
    let client: APIClient

    func list() async throws -> [APIKeySummary] {
        try await client.send(Endpoints.apiKeys(), as: APIKeyListResponse.self).apiKeys
    }

    func create(name: String) async throws -> CreatedAPIKey {
        try await client.send(Endpoints.createAPIKey(name: name), as: CreatedAPIKey.self)
    }

    func revoke(id: String) async throws {
        _ = try await client.sendData(Endpoints.revokeAPIKey(id: id))
    }
}
