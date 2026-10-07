import Foundation
import SwiftData

/// Table `progress_photos` (spec §5). Bytes live in private R2 and are cached locally by `PhotoStore`.
/// A new local photo is not synced as a row: `PhotoUploader` uploads it and the server creates the row.
@Model
final class ProgressPhoto {
    #Index<ProgressPhoto>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var r2Key: String
    var pose: String
    var at: Date
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool
    /// Local only: true once the image is in R2 (after upload, or for rows pulled from the server).
    var isUploaded: Bool

    init(id: UUID = UUIDv7.make(), r2Key: String, pose: String, at: Date, now: Date = .now) {
        self.id = id; self.r2Key = r2Key; self.pose = pose; self.at = at
        self.createdAt = now; self.updatedAt = now; self.deletedAt = nil; self.serverSeq = 0
        self.needsSync = false
        self.isUploaded = !r2Key.isEmpty
    }

    static func find(id: UUID, in context: ModelContext) throws -> ProgressPhoto? {
        var d = FetchDescriptor<ProgressPhoto>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension ProgressPhoto: SyncRecord {
    static let tableName = "progress_photos"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["r2_key"] = .string(r2Key)
        row["pose"] = .string(pose)
        row["at"] = .from(at)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let p = existing ?? {
            let p = ProgressPhoto(id: id, r2Key: "", pose: "front", at: .distantPast)
            context.insert(p)
            return p
        }()
        p.r2Key = row.string("r2_key") ?? p.r2Key
        p.pose = row.string("pose") ?? p.pose
        p.at = row.date("at") ?? p.at
        p.isUploaded = !p.r2Key.isEmpty
        p.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [ProgressPhoto] {
        try context.fetch(FetchDescriptor<ProgressPhoto>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [ProgressPhoto] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<ProgressPhoto>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
