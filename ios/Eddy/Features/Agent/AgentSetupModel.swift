import Foundation
import Observation
import UIKit

/// The "Connect an agent" screen's state: the setup content (the last good response, cached on disk so the screen
/// opens at once and offline, refreshed each time it opens) and an API key created in place, shown once and filled
/// into the snippets.
@MainActor
@Observable
final class AgentSetupModel {
    private(set) var content: AgentSetupContent?
    private(set) var isRefreshing = false
    /// The last refresh failed (offline, server error or an unreadable response).
    private(set) var refreshFailed = false
    /// A key made on this screen. Its plaintext lives only here: it is shown once, never stored.
    private(set) var createdKey: CreatedAPIKey?
    private(set) var isCreatingKey = false
    var errorMessage: String?
    /// The snippet whose Copy was tapped last, while its "Copied" shows.
    private(set) var copiedId: String?
    /// Bumped on every copy (the haptic's trigger).
    private(set) var copyCount = 0

    @ObservationIgnored private var cacheLoaded = false
    @ObservationIgnored private var copiedReset: Task<Void, Never>?
    @ObservationIgnored private let fetch: @Sendable () async throws -> Data
    @ObservationIgnored private let keys: any APIKeysService
    @ObservationIgnored private let pasteboard: @MainActor (String) -> Void
    @ObservationIgnored private let cacheURL: URL

    nonisolated static var defaultCacheURL: URL {
        URL.applicationSupportDirectory.appending(path: "agent-setup.json")
    }

    static let newKeyName = "My agent"
    static let copiedFor: Duration = .seconds(1.5)

    init(fetch: @escaping @Sendable () async throws -> Data, keys: any APIKeysService,
         cacheURL: URL = AgentSetupModel.defaultCacheURL, initialKey: CreatedAPIKey? = nil,
         pasteboard: @escaping @MainActor (String) -> Void = { UIPasteboard.general.string = $0 }) {
        self.fetch = fetch
        self.keys = keys
        self.cacheURL = cacheURL
        self.createdKey = initialKey
        self.pasteboard = pasteboard
    }

    /// Nothing cached and the refresh failed: the screen says so and links the full guide.
    var isUnavailable: Bool { content == nil && refreshFailed }

    /// The key snippets show: the one made here, else none (the template's example key).
    var apiKey: String? { createdKey?.key }

    /// Reads the cached response once. Cheap enough to call while the screen appears, so it opens with content.
    func loadCached() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard content == nil, let data = try? Data(contentsOf: cacheURL) else { return }
        content = try? AgentSetupContent.decode(data)
    }

    /// Fetches the content; on success shows it and caches the response, on failure keeps what is shown.
    func refresh() async {
        loadCached()
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let data = try await fetch()
            let fresh = try AgentSetupContent.decode(data)
            if fresh != content { content = fresh }
            refreshFailed = false
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        } catch {
            refreshFailed = true
        }
    }

    func createKey() async {
        guard !isCreatingKey else { return }
        isCreatingKey = true
        defer { isCreatingKey = false }
        do {
            createdKey = try await keys.create(name: Self.newKeyName)
        } catch {
            errorMessage = "Couldn't create the key. \(APIKeysViewModel.describe(error))"
        }
    }

    /// A template with the server URL and this screen's key (or the example key) in place.
    func filled(_ template: String) -> String {
        content?.filled(template, apiKey: apiKey) ?? template
    }

    /// Copies `text`, and shows "Copied" on the control named `id` for a moment.
    func copy(_ text: String, id: String) {
        pasteboard(text)
        copiedId = id
        copyCount += 1
        copiedReset?.cancel()
        copiedReset = Task { [weak self] in
            try? await Task.sleep(for: Self.copiedFor)
            guard !Task.isCancelled else { return }
            self?.copiedId = nil
        }
    }
}

extension AgentSetupModel {
    /// The model wired to the app: the live API and API-key service, or fixtures in UI-test runs (no network).
    static func live(app: AppModel, initialKey: CreatedAPIKey? = nil) -> AgentSetupModel {
        if app.isUITesting {
            return AgentSetupModel(fetch: UITestAgentSetup.fetch, keys: UITestAPIKeysService(),
                                   cacheURL: UITestAgentSetup.cacheURL, initialKey: initialKey)
        }
        let api = app.api
        return AgentSetupModel(fetch: { try await api.sendData(Endpoints.agentSetup()) },
                               keys: LiveAPIKeysService(client: api), initialKey: initialKey)
    }
}
