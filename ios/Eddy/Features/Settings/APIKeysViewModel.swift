import Foundation
import Observation

@MainActor
@Observable
final class APIKeysViewModel {
    private(set) var keys: [APIKeySummary] = []
    private(set) var isLoading = false
    var errorMessage: String?
    /// The plaintext of a key that was just created. The UI shows it once, then clears it.
    var newKey: CreatedAPIKey?

    private let service: any APIKeysService

    init(service: any APIKeysService) {
        self.service = service
    }

    var activeKeys: [APIKeySummary] { keys.filter { !$0.isRevoked } }
    var revokedKeys: [APIKeySummary] { keys.filter(\.isRevoked) }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            keys = try await service.list()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load API keys. \(APIError.message(for: error))"
        }
    }

    func create(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60 else {
            errorMessage = "Give the key a name (up to 60 characters)."
            return
        }
        do {
            newKey = try await service.create(name: trimmed)
            await load()
        } catch {
            errorMessage = "Couldn't create the key. \(APIError.message(for: error))"
        }
    }

    func revoke(_ key: APIKeySummary) async {
        do {
            try await service.revoke(id: key.id)
            await load()
        } catch {
            errorMessage = "Couldn't revoke \(key.name). \(APIError.message(for: error))"
        }
    }

    func dismissNewKey() {
        newKey = nil
    }

    /// Moved to `APIError.message(for:)`; kept only until AccountDataModel's two calls move over.
    @available(*, deprecated, renamed: "APIError.message(for:)")
    static func describe(_ error: Error) -> String {
        APIError.message(for: error)
    }
}
