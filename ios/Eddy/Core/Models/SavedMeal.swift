import Foundation
import SwiftData

/// A named group of food lines logged together (table `saved_meals`, M9).
@Model
final class SavedMeal {
    #Index<SavedMeal>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var name: String
    var itemsData: Data
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, items: [SavedMealItem], now: Date = .now) {
        self.id = id
        self.name = name
        self.itemsData = JSONBlob.encode(items)
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var items: [SavedMealItem] {
        get { JSONBlob.decode([SavedMealItem].self, itemsData) ?? [] }
        set { itemsData = JSONBlob.encode(newValue) }
    }

    var totalProteinG: Double {
        (items.reduce(0) { $0 + $1.proteinG } * 10).rounded() / 10
    }

    static func find(id: UUID, in context: ModelContext) throws -> SavedMeal? {
        var d = FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension SavedMeal: SyncRecord {
    static let tableName = "saved_meals"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["items"] = (try? JSONValue.encode(items)) ?? .array([])
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let meal = existing ?? {
            let m = SavedMeal(id: id, name: "", items: [], now: incoming)
            context.insert(m)
            return m
        }()
        meal.name = row.string("name") ?? meal.name
        meal.items = row.json("items", as: [SavedMealItem].self) ?? []
        meal.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [SavedMeal] {
        try context.fetch(FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [SavedMeal] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<SavedMeal>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
