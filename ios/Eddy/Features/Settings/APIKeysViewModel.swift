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
            errorMessage = "Couldn't load API keys. \(Self.describe(error))"
        }
    }

    func create(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 60 else {
            errorMessage = "Give the key a name of up to 60 characters, for example \"Claude Code\"."
            return
        }
        do {
            newKey = try await service.create(name: trimmed)
            await load()
        } catch {
            errorMessage = "Couldn't create the key. \(Self.describe(error))"
        }
    }

    func revoke(_ key: APIKeySummary) async {
        do {
            try await service.revoke(id: key.id)
            await load()
        } catch {
            errorMessage = "Couldn't revoke \(key.name). \(Self.describe(error))"
        }
    }

    func dismissNewKey() {
        newKey = nil
    }

    /// The server's own message when there is one; APIError's default description says nothing useful.
    static func describe(_ error: Error) -> String {
        switch error as? APIError {
        case .server(_, _, let message): message
        case .transport: "Check your connection and try again."
        case .unauthorized: "Sign in again."
        default: error.localizedDescription
        }
    }
}
