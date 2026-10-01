import Foundation

enum ExportError: Error, Equatable {
    case http(Int)
}

struct ExportService: Sendable {
    let transport: any AuthorizedTransport

    func downloadWorkoutsCSV(into directory: URL = FileManager.default.temporaryDirectory) async throws -> URL {
        var request = URLRequest(url: transport.baseURL.appending(path: "v1/export/workouts.csv"))
        request.httpMethod = "GET"
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else { throw ExportError.http(response.statusCode) }
        let name = Self.filename(from: response.value(forHTTPHeaderField: "Content-Disposition")) ?? "eddy-workouts.csv"
        let url = directory.appending(path: name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// The quoted filename from Content-Disposition, or nil when missing or containing a path separator.
    static func filename(from disposition: String?) -> String? {
        guard let disposition, let match = disposition.firstMatch(of: /filename="([^"]+)"/) else { return nil }
        let name = String(match.1)
        guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { return nil }
        return name
    }
}
