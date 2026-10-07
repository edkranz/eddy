import Foundation
import SwiftData

/// A SwiftData model mirrored to a synced D1 table (contracts §5, §10).
///
/// Deviation from contracts §10: the identity requirement is `syncId: String` (the lowercase wire id)
/// instead of `id: UUID`, because `Exercise` is synced (custom rows) but keeps `id: String`
/// so reference slugs and custom UUIDv7 ids share one table.
protocol SyncRecord: PersistentModel {
    static var tableName: String { get }
    var syncId: String { get }
    var createdAt: Date { get set }
    var updatedAt: Date { get set }
    var deletedAt: Date? { get set }
    var serverSeq: Int { get set }
    var needsSync: Bool { get set }
    /// Snake_case wire row including id and the created/updated/deleted columns.
    func toRow() -> Row
    /// Upsert by id, last-writer-wins on updated_at. Never re-marks the row dirty.
    static func apply(row: Row, in context: ModelContext) throws
    /// Rows with `needsSync == true`.
    static func fetchDirty(in context: ModelContext) throws -> [Self]
    /// The local rows (live or tombstoned) whose `syncId` is among `syncIds`, in one fetch.
    static func rows(syncIds: [String], in context: ModelContext) throws -> [Self]
}

/// The local rows a sync page touches, fetched with one query per table before the page is applied
/// (`SyncEngine.applyPage`), instead of one `find` per row. Set as a task local for the synchronous apply loop only.
struct SyncPagePrefetch: @unchecked Sendable {   // holds main-context models; read only inside that same apply loop
    /// Table → wire id → local row. Only ids that appear once in the page: a repeated id falls back to `find`, which
    /// sees the row an earlier change in the page inserted.
    var rows: [String: [String: any PersistentModel]] = [:]
    /// Table → the ids looked up (an id here but not in `rows` has no local row).
    var ids: [String: Set<String>] = [:]

    @TaskLocal static var current: SyncPagePrefetch?

    /// The row with wire id `id`: from the page's prefetch when it covers the id, else `find`.
    static func existing<T: SyncRecord>(_ id: String, find: () throws -> T?) rethrows -> T? {
        if let page = current, page.ids[T.tableName]?.contains(id) == true {
            return page.rows[T.tableName]?[id] as? T
        }
        return try find()
    }

    /// Wire ids compare as `syncId` does: lowercase UUID strings; other ids (exercise slugs) as sent.
    static func normalized(_ id: String) -> String {
        UUID(uuidString: id)?.wireString ?? id
    }
}

extension SyncRecord {
    /// Call after every local mutation.
    func touch(at date: Date = .now) {
        updatedAt = date
        needsSync = true
    }

    /// Soft delete: sets the tombstone and marks the row for sync.
    func markDeleted(at date: Date = .now) {
        deletedAt = date
        touch(at: date)
    }

    var isDeleted: Bool { deletedAt != nil }

    /// The standard sync columns every row carries on the wire (user_id and server_seq are server-owned).
    func syncColumns() -> Row {
        [
            "id": .string(syncId),
            "created_at": .from(createdAt),
            "updated_at": .from(updatedAt),
            "deleted_at": .from(deletedAt),
        ]
    }

    /// Copies the standard columns from a server row and marks the row clean.
    func applySyncColumns(_ row: Row) {
        if let c = row.date("created_at") { createdAt = c }
        if let u = row.date("updated_at") { updatedAt = u }
        deletedAt = row.date("deleted_at")
        serverSeq = row.int("server_seq") ?? serverSeq
        needsSync = false
    }

    /// Last-writer-wins: a local row with unsynced edits newer than the incoming row is kept.
    static func shouldApply(incomingUpdatedAt: Date, over existing: Self?) -> Bool {
        guard let existing else { return true }
        if existing.needsSync && existing.updatedAt > incomingUpdatedAt { return false }
        return true
    }
}
