import Foundation
import Testing
@testable import Eddy

/// GET /v1/agent-setup's body for production, written by `pnpm -C backend agent-setup:export` (the backend test fails
/// when it is stale).
private func fixtureData() throws -> Data {
    final class Token {}
    let url = try #require(Bundle(for: Token.self).url(forResource: "agent-setup", withExtension: "json"))
    return try Data(contentsOf: url)
}

private func tempCacheURL() -> URL {
    URL.temporaryDirectory.appending(path: "agent-setup-test-\(UUID().uuidString).json")
}

private struct Offline: Error {}

/// Serves queued responses; an empty queue is offline.
private final class FakeFetch: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [Result<Data, Error>]
    private(set) var calls = 0

    init(_ responses: [Result<Data, Error>]) {
        self.responses = responses
    }

    @Sendable func fetch() async throws -> Data {
        let next: Result<Data, Error> = lock.withLock {
            calls += 1
            return responses.isEmpty ? .failure(Offline()) : responses.removeFirst()
        }
        return try next.get()
    }
}

struct AgentSetupContentTests {
    @Test func decodesTheServerResponse() throws {
        let content = try AgentSetupContent.decode(fixtureData())
        #expect(content.v == 1)
        #expect(content.mcpUrl == "https://api.eddy.au/mcp")
        #expect(content.guideUrl == "https://api.eddy.au/docs/mcp")
        #expect(content.recommendedLabel == "★ Recommended")
        #expect(!content.tagline.isEmpty)
        #expect(content.methods.map(\.id) == ["oauth", "api_key"])
        #expect(content.recommendedMethod?.isOAuth == true)
        #expect(content.apiKeyMethod?.recommended == false)
        #expect(content.clients.count == 9)
        #expect(content.clients.allSatisfy { $0.setup.first?.method == "oauth" })
        #expect(content.clients.first { $0.id == "chatgpt" }?.setup.map(\.method) == ["oauth"])
        #expect(content.firstPrompts.first == "Use Eddy to plan today's workout.")
        let claudeCode = try #require(content.clients.first { $0.id == "claude-code" })
        #expect(claudeCode.setup.first?.blocks.first == .snippet(id: "claude-code-oauth",
                                                                 template: "claude mcp add --transport http eddy {{MCP_URL}}"))
    }

    @Test func skipsBlockTypesItDoesNotKnow() throws {
        let json = #"{"type":"video","url":"https://x.test"}"#
        #expect(try JSONDecoder().decode(AgentSetupContent.Block.self, from: Data(json.utf8)) == .unknown)
        let steps = #"{"type":"steps","items":["a","b"]}"#
        #expect(try JSONDecoder().decode(AgentSetupContent.Block.self, from: Data(steps.utf8)) == .steps(["a", "b"]))
    }

    @Test func refusesAnotherVersion() throws {
        let data = try fixtureData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["v"] = 2
        let v2 = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: AgentSetupContent.DecodeError.unsupportedVersion(2)) { try AgentSetupContent.decode(v2) }
    }

    @Test func fillsTheServerURLAndTheKey() throws {
        let content = try AgentSetupContent.decode(fixtureData())
        let template = #"claude mcp add --transport http eddy {{MCP_URL}} --header "Authorization: Bearer {{API_KEY}}""#
        #expect(content.filled(template, apiKey: nil)
            == #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer eddy_…""#)
        #expect(content.filled(template, apiKey: "eddy_abc123")
            == #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer eddy_abc123""#)
        // Every snippet is left with no placeholder.
        let templates = (content.methods.flatMap(\.blocks) + content.clients.flatMap { $0.setup.flatMap(\.blocks) })
            .compactMap { block -> String? in if case .snippet(_, let t) = block { t } else { nil } }
        #expect(templates.count > 10)
        for t in templates {
            let filled = content.filled(t, apiKey: "eddy_k")
            #expect(!filled.contains("{{"), "\(filled)")
        }
    }

    @Test func rendersInlineMarkdown() {
        let text = AgentSetupContent.inline("Run `/mcp` and pick **eddy**")
        #expect(String(text.characters) == "Run /mcp and pick eddy")
    }
}

@MainActor
struct AgentSetupModelTests {
    @Test func refreshShowsAndCachesTheContentSoTheNextScreenOpensWithIt() async throws {
        let cache = tempCacheURL()
        defer { try? FileManager.default.removeItem(at: cache) }
        let fetch = FakeFetch([.success(try fixtureData())])
        let first = AgentSetupModel(fetch: fetch.fetch, keys: MockAPIKeysService(), cacheURL: cache)
        first.loadCached()
        #expect(first.content == nil)
        await first.refresh()
        #expect(first.content?.mcpUrl == "https://api.eddy.au/mcp")
        #expect(!first.refreshFailed)
        #expect(FileManager.default.fileExists(atPath: cache.path()))

        // Offline now: a new screen opens with the cached copy before any fetch, and keeps it when the refresh fails.
        let offline = FakeFetch([])
        let second = AgentSetupModel(fetch: offline.fetch, keys: MockAPIKeysService(), cacheURL: cache)
        second.loadCached()
        #expect(second.content == first.content)
        #expect(offline.calls == 0)
        await second.refresh()
        #expect(offline.calls == 1)
        #expect(second.refreshFailed)
        #expect(second.content == first.content)
        #expect(!second.isUnavailable)
    }

    @Test func offlineWithNothingCachedIsUnavailable() async {
        let cache = tempCacheURL()
        let model = AgentSetupModel(fetch: FakeFetch([]).fetch, keys: MockAPIKeysService(), cacheURL: cache)
        #expect(!model.isUnavailable)   // still loading
        await model.refresh()
        #expect(model.content == nil)
        #expect(model.isUnavailable)
        #expect(!FileManager.default.fileExists(atPath: cache.path()))
    }

    @Test func anUnreadableResponseKeepsTheCachedCopy() async throws {
        let cache = tempCacheURL()
        defer { try? FileManager.default.removeItem(at: cache) }
        try fixtureData().write(to: cache)
        let model = AgentSetupModel(fetch: FakeFetch([.success(Data("{\"v\":1}".utf8))]).fetch,
                                    keys: MockAPIKeysService(), cacheURL: cache)
        await model.refresh()
        #expect(model.content?.clients.count == 9)
        #expect(model.refreshFailed)
        #expect(try Data(contentsOf: cache) == fixtureData())
    }

    @Test func aCreatedKeyIsFilledIntoTheSnippets() async throws {
        let cache = tempCacheURL()
        defer { try? FileManager.default.removeItem(at: cache) }
        let model = AgentSetupModel(fetch: FakeFetch([.success(try fixtureData())]).fetch,
                                    keys: MockAPIKeysService(), cacheURL: cache)
        await model.refresh()
        #expect(model.filled("Bearer {{API_KEY}} at {{MCP_URL}}") == "Bearer eddy_… at https://api.eddy.au/mcp")
        await model.createKey()
        let key = try #require(model.createdKey)
        #expect(key.name == AgentSetupModel.newKeyName)
        #expect(model.apiKey == key.key)
        #expect(model.filled("Bearer {{API_KEY}}") == "Bearer \(key.key)")
        // The key is never cached with the content.
        #expect(try String(contentsOf: cache, encoding: .utf8).contains(key.key) == false)
    }

    @Test func aKeyFromTheAPIKeysScreenIsFilledIn() async throws {
        let key = CreatedAPIKey(id: "k", name: "Claude", prefix: "eddy_p", key: "eddy_p_secret", createdAt: "2026-10-08T00:00:00.000Z")
        let model = AgentSetupModel(fetch: FakeFetch([.success(try fixtureData())]).fetch, keys: MockAPIKeysService(),
                                    cacheURL: tempCacheURL(), initialKey: key)
        await model.refresh()
        #expect(model.filled("{{API_KEY}}") == "eddy_p_secret")
    }

    @Test func aFailedKeyCreationSaysSo() async {
        let service = MockAPIKeysService()
        await service.setFailNextCall(true)
        let model = AgentSetupModel(fetch: FakeFetch([]).fetch, keys: service, cacheURL: tempCacheURL())
        await model.createKey()
        #expect(model.createdKey == nil)
        #expect(model.errorMessage?.hasPrefix("Couldn't create the key.") == true)
    }

    @Test func copyPutsTheTextOnThePasteboardAndShowsCopiedBriefly() async throws {
        var pasted: [String] = []
        let model = AgentSetupModel(fetch: FakeFetch([]).fetch, keys: MockAPIKeysService(), cacheURL: tempCacheURL(),
                                    pasteboard: { pasted.append($0) })
        model.copy("https://api.eddy.au/mcp", id: "url")
        #expect(pasted == ["https://api.eddy.au/mcp"])
        #expect(model.copiedId == "url")
        #expect(model.copyCount == 1)
        model.copy("eddy_k", id: "apiKey")
        #expect(model.copiedId == "apiKey")
        #expect(model.copyCount == 2)
        try await Task.sleep(for: AgentSetupModel.copiedFor + .milliseconds(300))
        #expect(model.copiedId == nil)
    }
}
