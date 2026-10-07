import Foundation
import SwiftData

/// Table `routines`. The TemplateDoc is stored as JSON bytes so it round-trips exactly.
@Model
final class Routine {
    #Index<Routine>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var folderId: UUID?
    var name: String
    var notes: String?
    var docData: Data
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool
    /// `templateDoc`/`doc` decoded once per `docData` (not stored).
    @Transient private var docMemo = TemplateDocMemo()

    init(id: UUID = UUIDv7.make(), folderId: UUID? = nil, name: String, notes: String? = nil,
         doc: TemplateDoc = .empty, sort: Int = 0, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.folderId = folderId; self.name = name; self.notes = notes
        self.docData = (try? JSONEncoder().encode(doc)) ?? Data()
        self.sort = sort; self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil
        self.serverSeq = 0; self.needsSync = needsSync
    }

    /// The routine's TemplateDoc (contracts §8).
    var doc: TemplateDoc {
        get { docMemo.doc(for: docData) ?? .empty }
        set { docData = (try? JSONEncoder().encode(newValue)) ?? docData }
    }

    static func find(id: UUID, in context: ModelContext) throws -> Routine? {
        var d = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension Routine: SyncRecord {
    static let tableName = "routines"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["folder_id"] = .from(folderId)
        row["name"] = .string(name)
        row["notes"] = .from(notes)
        row["doc"] = (try? JSONDecoder().decode(JSONValue.self, from: docData)) ?? .null
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let r = existing ?? {
            let r = Routine(id: id, name: "")
            context.insert(r)
            return r
        }()
        r.folderId = row.uuid("folder_id")
        r.name = row.string("name") ?? ""
        r.notes = row.string("notes")
        if let doc = row.json("doc", as: TemplateDoc.self) { r.doc = doc }
        r.sort = row.int("sort") ?? 0
        r.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Routine] {
        try context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [Routine] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
