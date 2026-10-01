import Foundation
import SwiftData

enum PhotoImportError: Error, Equatable {
    case unreadableImage
}

@MainActor
final class PhotoUploader {
    let api: PhotoAPI
    let store: PhotoStore

    init(api: PhotoAPI, store: PhotoStore = .shared) {
        self.api = api
        self.store = store
    }

    /// Saves a downscaled JPEG locally and inserts a pending `ProgressPhoto`. Works offline.
    @discardableResult
    func importPhoto(_ original: Data, pose: String, at: Date, in context: ModelContext) throws -> ProgressPhoto {
        guard let jpeg = ImageDownscaler.jpeg(from: original) else { throw PhotoImportError.unreadableImage }
        let photo = ProgressPhoto(id: UUIDv7.make(), r2Key: "", pose: pose, at: at)
        try store.save(jpeg, id: photo.id)
        context.insert(photo)
        try context.save()
        return photo
    }

    /// Uploads every pending, non-deleted photo. Failures stay pending. Returns the number uploaded.
    @discardableResult
    func uploadPending(in context: ModelContext) async -> Int {
        let pending = (try? context.fetch(FetchDescriptor<ProgressPhoto>(
            predicate: #Predicate { $0.isUploaded == false && $0.deletedAt == nil }))) ?? []
        var uploaded = 0
        for photo in pending {
            guard let jpeg = store.load(id: photo.id) else { continue }
            do {
                let row = try await api.upload(id: photo.id, pose: photo.pose, at: photo.at, jpeg: jpeg)
                photo.r2Key = row.r2Key
                photo.serverSeq = row.serverSeq
                photo.isUploaded = true
                photo.needsSync = false
                if let updatedAt = ISO8601.date(from: row.updatedAt) { photo.updatedAt = updatedAt }
                uploaded += 1
            } catch {
                continue
            }
        }
        try? context.save()
        return uploaded
    }
}
