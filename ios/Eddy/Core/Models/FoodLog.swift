import Foundation
import SwiftData

/// One protein entry (table `food_logs`, M9).
@Model
final class FoodLog {
    #Index<FoodLog>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var at: Date
    /// "afcd-…", "off-…", "usda-…" or a CustomFood wire id; nil for quick add.
    var foodId: String?
    var grams: Double?
    var proteinG: Double
    var kcal: Double?
    /// Display label snapshot (contracts §0 item 8).
    var note: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), at: Date, foodId: String? = nil, grams: Double? = nil, proteinG: Double,
         kcal: Double? = nil, note: String? = nil, now: Date = .now) {
        self.id = id
        self.at = at
        self.foodId = foodId
        self.grams = grams
        self.proteinG = proteinG
        self.kcal = kcal
        self.note = note
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var displayTitle: String {
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return note }
        return "Quick add"
    }

    static func find(id: UUID, in context: ModelContext) throws -> FoodLog? {
        var d = FetchDescriptor<FoodLog>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension FoodLog: SyncRecord {
    static let tableName = "food_logs"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["at"] = .from(at)
        row["food_id"] = .from(foodId)
        row["grams"] = .from(grams)
        row["protein_g"] = .number(proteinG)
        row["kcal"] = .from(kcal)
        row["note"] = .from(note)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let log = existing ?? {
            let l = FoodLog(id: id, at: incoming, proteinG: 0, now: incoming)
            context.insert(l)
            return l
        }()
        log.at = row.date("at") ?? log.at
        log.foodId = row.string("food_id")
        log.grams = RowField.double(row, "grams")
        log.proteinG = RowField.double(row, "protein_g") ?? log.proteinG
        log.kcal = RowField.double(row, "kcal")
        log.note = row.string("note")
        log.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [FoodLog] {
        try context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [FoodLog] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
