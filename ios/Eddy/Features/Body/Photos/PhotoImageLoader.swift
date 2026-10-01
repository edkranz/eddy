import Foundation

enum PhotoImageLoader {
    /// Local cache first; otherwise download (only for uploaded photos) and cache.
    static func data(for id: UUID, isUploaded: Bool, api: PhotoAPI, store: PhotoStore) async -> Data? {
        if let cached = store.load(id: id) { return cached }
        guard isUploaded, let data = try? await api.download(id: id) else { return nil }
        try? store.save(data, id: id)
        return data
    }
}
