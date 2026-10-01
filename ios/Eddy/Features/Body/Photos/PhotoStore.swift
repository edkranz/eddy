import Foundation

/// On-device JPEG cache for progress photos, keyed by photo id.
struct PhotoStore: Sendable {
    let directory: URL

    static let shared = PhotoStore(directory: URL.applicationSupportDirectory.appending(path: "ProgressPhotos", directoryHint: .isDirectory))

    func url(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString.lowercased()).jpg")
    }

    func save(_ data: Data, id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(for: id), options: [.atomic, .completeFileProtection])
    }

    func load(id: UUID) -> Data? {
        try? Data(contentsOf: url(for: id))
    }

    func remove(id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    /// Deletes every cached photo (sign-out), so the next account never finds this user's images on disk.
    func removeAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
