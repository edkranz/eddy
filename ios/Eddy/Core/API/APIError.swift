import Foundation

/// Errors surfaced by APIClient. Server errors carry the contract error shape
/// `{ "error": { "code", "message", "details"? } }`.
enum APIError: Error, Equatable, Sendable {
    /// Refresh failed or no session: the user must sign in again.
    case unauthorized
    /// Any non-2xx response other than an unrecoverable 401.
    case server(status: Int, code: String, message: String)
    /// No network, timeout, DNS, TLS.
    case transport(String)
    /// The body did not match the expected type.
    case decoding(String)

    var isOffline: Bool {
        if case .transport = self { return true }
        return false
    }
}

struct APIErrorBody: Decodable, Sendable {
    struct Inner: Decodable, Sendable { let code: String; let message: String }
    let error: Inner
}
