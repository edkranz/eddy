import Foundation

/// Reads JSON fixtures shared with the backend straight from the repo checkout.
/// The simulator can read host paths, so both languages test against the same file.
enum RepoFixtures {
    static let repoRoot: URL = {
        var url = URL(filePath: #filePath) // <repo>/ios/EddyTests/History/RepoFixtures.swift
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }()

    static func decode<T: Decodable>(_ type: T.Type, _ relativePath: String) throws -> T {
        let data = try Data(contentsOf: repoRoot.appending(path: relativePath))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }

    static func isoDate(_ text: String) throws -> Date {
        try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }
}
