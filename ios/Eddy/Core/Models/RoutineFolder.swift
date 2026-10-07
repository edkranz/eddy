import Foundation
import SwiftData

/// Table `routine_folders`.
@Model
final class RoutineFolder {
    #Index<RoutineFolder>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var name: String
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, sort: Int = 0, createdAt: Date = .now,
         updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.sort = sort; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    static func find(id: UUID, in context: ModelContext) throws -> RoutineFolder? {
        var d = FetchDescriptor<RoutineFolder>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension RoutineFolder: SyncRecord {
    static let tableName = "routine_folders"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let f = existing ?? {
            let f = RoutineFolder(id: id, name: "")
            context.insert(f)
            return f
        }()
        f.name = row.string("name") ?? ""
        f.sort = row.int("sort") ?? 0
        f.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [RoutineFolder] {
        try context.fetch(FetchDescriptor<RoutineFolder>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [RoutineFolder] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<RoutineFolder>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
