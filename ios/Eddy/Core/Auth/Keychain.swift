import Foundation
import Security
import Synchronization

/// Persists the session. Implementations must be thread-safe.
protocol TokenStore: Sendable {
    func load() -> AuthTokens?
    func save(_ tokens: AuthTokens)
    func clear()
}

/// Stores the session as one JSON item in the Keychain (generic password).
struct KeychainTokenStore: TokenStore {
    var service = "au.eddy.app.session"
    var account = "default"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func load() -> AuthTokens? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AuthTokens.self, from: data)
    }

    func save(_ tokens: AuthTokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

/// Used by tests and by the UI-testing launch mode.
final class InMemoryTokenStore: TokenStore {
    private let value: Mutex<AuthTokens?>
    init(_ initial: AuthTokens? = nil) { value = Mutex(initial) }
    func load() -> AuthTokens? { value.withLock { $0 } }
    func save(_ tokens: AuthTokens) { value.withLock { $0 = tokens } }
    func clear() { value.withLock { $0 = nil } }
}
