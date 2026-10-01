import Foundation
import Synchronization
@testable import Eddy

final class MockTransport: AuthorizedTransport {
    typealias Reply = (status: Int, body: Data, headers: [String: String])

    let baseURL = URL(string: "https://api.test")!
    private let recorded = Mutex<[URLRequest]>([])
    private let handler: @Sendable (URLRequest) throws -> Reply

    init(handler: @escaping @Sendable (URLRequest) throws -> Reply) {
        self.handler = handler
    }

    var requests: [URLRequest] { recorded.withLock { $0 } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorded.withLock { $0.append(request) }
        let reply = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        return (reply.body, response)
    }
}
