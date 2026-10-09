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

    /// What to tell the user after "Couldn't …": the server's own message when there is one (APIError's default
    /// description says nothing useful), what to do when offline or signed out, else the error's description. Every
    /// screen that calls the API words its failures this way.
    static func message(for error: Error) -> String {
        switch error as? APIError {
        case .server(_, _, let message): message
        case .transport: "Check your connection and try again."
        case .unauthorized: "Sign in again."
        default: error.localizedDescription
        }
    }
}

struct APIErrorBody: Decodable, Sendable {
    struct Inner: Decodable, Sendable { let code: String; let message: String }
    let error: Inner
}
