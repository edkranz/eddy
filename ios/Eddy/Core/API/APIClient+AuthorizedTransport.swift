import Foundation

extension APIClient: AuthorizedTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await perform(request)
    }
}
