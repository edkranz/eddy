import Foundation
import SwiftData

enum PhotoImportError: Error, Equatable {
    case unreadableImage
}

@MainActor
final class PhotoUploader {
    let api: PhotoAPI
    let store: PhotoStore
    /// Set by `uploadPending` when the server has no photo storage yet (503 `storage_unavailable`).
    private(set) var storageUnavailable = false

    init(api: PhotoAPI, store: PhotoStore = .shared) {
        self.api = api
        self.store = store
    }

    /// Saves a downscaled JPEG locally and inserts a pending `ProgressPhoto`. Works offline. The downscale and the
    /// file write run off the main actor; only the insert runs on it.
    @discardableResult
    func importPhoto(_ original: Data, pose: String, at: Date, in context: ModelContext) async throws -> ProgressPhoto {
        let id = UUIDv7.make()
        let store = self.store
        try await Task.detached(priority: .userInitiated) {
            guard let jpeg = ImageDownscaler.jpeg(from: original) else { throw PhotoImportError.unreadableImage }
            try store.save(jpeg, id: id)
        }.value
        let photo = ProgressPhoto(id: id, r2Key: "", pose: pose, at: at)
        context.insert(photo)
        try context.save()
        return photo
    }

    /// Tombstones the photo (synced like any delete) and removes its cached JPEG from this device.
    func delete(_ photo: ProgressPhoto, in context: ModelContext) throws {
        photo.markDeleted()
        store.remove(id: photo.id)
        try context.save()
    }

    /// Uploads every pending, non-deleted photo. Failures stay pending. Returns the number uploaded.
    @discardableResult
    func uploadPending(in context: ModelContext) async -> Int {
        let pending = (try? context.fetch(FetchDescriptor<ProgressPhoto>(
            predicate: #Predicate { $0.isUploaded == false && $0.deletedAt == nil }))) ?? []
        var uploaded = 0
        for pendingPhoto in pending {
            let id = pendingPhoto.id
            guard let jpeg = store.load(id: id) else { continue }
            do {
                let row = try await api.upload(id: id, pose: pendingPhoto.pose, at: pendingPhoto.at, jpeg: jpeg)
                // The user may have deleted the photo (or signed out) while it uploaded. Leave a tombstone dirty so
                // it still syncs; the server then purges the bytes.
                guard let photo = try? ProgressPhoto.find(id: id, in: context), photo.deletedAt == nil else { continue }
                photo.r2Key = row.r2Key
                photo.serverSeq = row.serverSeq
                photo.isUploaded = true
                photo.needsSync = false
                if let updatedAt = ISO8601.date(from: row.updatedAt) { photo.updatedAt = updatedAt }
                uploaded += 1
            } catch PhotoAPIError.storageUnavailable {
                storageUnavailable = true
                break // every other upload would get the same answer
            } catch {
                continue
            }
        }
        try? context.save()
        return uploaded
    }
}
