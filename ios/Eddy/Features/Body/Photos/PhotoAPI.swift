import Foundation

struct UploadedPhoto: Decodable, Sendable, Equatable {
    let id: String
    let r2Key: String
    let pose: String
    let at: String
    let createdAt: String
    let updatedAt: String
    let serverSeq: Int
}

enum PhotoAPIError: LocalizedError, Equatable {
    case http(Int)
    /// 503 `storage_unavailable`: the server has no photo storage (R2) yet. Photos stay on this iPhone.
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .storageUnavailable: "Photo storage not set up yet"
        case .http(let status): "The server answered \(status)."
        }
    }

    static func from(status: Int, body: Data) -> PhotoAPIError {
        if status == 503, (try? JSONDecoder().decode(APIErrorBody.self, from: body))?.error.code == "storage_unavailable" {
            return .storageUnavailable
        }
        return .http(status)
    }
}

struct PhotoAPI: Sendable {
    let transport: any AuthorizedTransport

    func upload(id: UUID, pose: String, at: Date, jpeg: Data) async throws -> UploadedPhoto {
        let idString = id.uuidString.lowercased()
        var form = MultipartForm()
        form.addField("id", idString)
        form.addField("pose", pose)
        form.addField("at", ISO8601.string(from: at))
        form.addFile("file", filename: "\(idString).jpg", mimeType: "image/jpeg", data: jpeg)

        var request = URLRequest(url: transport.baseURL.appending(path: "v1/photos"))
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finalized()

        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else { throw PhotoAPIError.from(status: response.statusCode, body: data) }
        struct Envelope: Decodable { let photo: UploadedPhoto }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Envelope.self, from: data).photo
    }

    func download(id: UUID) async throws -> Data {
        var request = URLRequest(url: transport.baseURL.appending(path: "v1/photos/\(id.uuidString.lowercased())"))
        request.httpMethod = "GET"
        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else { throw PhotoAPIError.from(status: response.statusCode, body: data) }
        return data
    }
}
