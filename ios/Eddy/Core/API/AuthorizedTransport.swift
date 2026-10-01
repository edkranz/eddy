import Foundation

/// Minimal authenticated HTTP seam for features that need raw requests (multipart, binary, CSV).
/// The production conformance is APIClient (bearer token + refresh); tests use a mock.
protocol AuthorizedTransport: Sendable {
    var baseURL: URL { get }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}
