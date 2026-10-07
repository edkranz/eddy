import Foundation
import SwiftData

/// A user's own food. Synced as a `foods` row; the server always stores source 'custom' (contracts §0 items 7, 11).
@Model
final class CustomFood {
    #Index<CustomFood>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var name: String
    var brand: String?
    var barcode: String?
    var proteinPer100g: Double
    var kcalPer100g: Double?
    var servingsData: Data
    var searchKey: String
    var lastUsedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, brand: String? = nil, barcode: String? = nil,
         proteinPer100g: Double, kcalPer100g: Double? = nil, servings: [FoodServing] = [], now: Date = .now) {
        self.id = id
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.proteinPer100g = proteinPer100g
        self.kcalPer100g = kcalPer100g
        self.servingsData = JSONBlob.encode(servings)
        self.searchKey = FoodText.searchKey(name: name, brand: brand)
        self.lastUsedAt = nil
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var servings: [FoodServing] {
        get { JSONBlob.decode([FoodServing].self, servingsData) ?? [] }
        set { servingsData = JSONBlob.encode(newValue) }
    }

    func refreshSearchKey() {
        searchKey = FoodText.searchKey(name: name, brand: brand)
    }

    static func find(id: UUID, in context: ModelContext) throws -> CustomFood? {
        var d = FetchDescriptor<CustomFood>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension CustomFood: SyncRecord {
    static let tableName = "foods"
    var syncId: String { id.wireString }

    /// No `source` or `ref_version`: the server owns them (always 'custom' / NULL).
    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["brand"] = .from(brand)
        row["barcode"] = .from(barcode)
        row["protein_per_100g"] = .number(proteinPer100g)
        row["kcal_per_100g"] = .from(kcalPer100g)
        row["servings"] = (try? JSONValue.encode(servings)) ?? .array([])
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let food = existing ?? {
            let f = CustomFood(id: id, name: "", proteinPer100g: 0, now: incoming)
            context.insert(f)
            return f
        }()
        food.name = row.string("name") ?? food.name
        food.brand = row.string("brand")
        food.barcode = row.string("barcode")
        food.proteinPer100g = RowField.double(row, "protein_per_100g") ?? food.proteinPer100g
        food.kcalPer100g = RowField.double(row, "kcal_per_100g")
        food.servings = row.json("servings", as: [FoodServing].self) ?? []
        food.refreshSearchKey()
        food.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [CustomFood] {
        try context.fetch(FetchDescriptor<CustomFood>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [CustomFood] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<CustomFood>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
