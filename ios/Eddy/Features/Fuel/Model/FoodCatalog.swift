import Foundation
import SwiftData

/// Offline food lookups over bundled AFCD, cached online foods and custom foods.
struct FoodCatalog {
    let context: ModelContext

    func search(_ query: String, limit: Int = 25) throws -> [FoodItem] {
        let tokens = FoodRanker.tokenize(query)
        guard !tokens.isEmpty else { return [] }
        // Candidates hold any query word or synonym (AFCD says "boiled", never "cooked"); the ranker decides which
        // are matches. The ranker dedupes by id.
        var foods: [FoodItem] = []
        var customs: [FoodItem] = []
        for word in FoodRanker.candidateWords(tokens) {
            var foodQuery = FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.searchKey.contains(word) })
            foodQuery.fetchLimit = 400
            foods += try context.fetch(foodQuery).map(FoodItem.init(food:))
            customs += try context.fetch(FetchDescriptor<CustomFood>(
                predicate: #Predicate<CustomFood> { $0.deletedAt == nil && $0.searchKey.contains(word) }
            )).map(FoodItem.init(custom:))
        }
        return FoodRanker.rank(query, customs + foods, limit: limit)
    }

    func recent(limit: Int = 20) throws -> [FoodItem] {
        var foodQuery = FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.lastUsedAt != nil },
                                              sortBy: [SortDescriptor(\.lastUsedAt, order: .reverse)])
        foodQuery.fetchLimit = limit
        var customQuery = FetchDescriptor<CustomFood>(predicate: #Predicate<CustomFood> { $0.deletedAt == nil },
                                                      sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        customQuery.fetchLimit = limit
        let foods = try context.fetch(foodQuery).map { ($0.lastUsedAt ?? .distantPast, FoodItem(food: $0)) }
        let customs = try context.fetch(customQuery).map { ($0.lastUsedAt ?? $0.updatedAt, FoodItem(custom: $0)) }
        return (foods + customs).sorted { $0.0 > $1.0 }.prefix(limit).map(\.1)
    }

    func item(id: String) throws -> FoodItem? {
        if let uuid = UUID(uuidString: id),
           let custom = try context.fetch(FetchDescriptor<CustomFood>(predicate: #Predicate<CustomFood> { $0.id == uuid })).first,
           custom.deletedAt == nil {
            return FoodItem(custom: custom)
        }
        return try context.fetch(FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.id == id })).first.map(FoodItem.init(food:))
    }

    func item(barcode code: String) throws -> FoodItem? {
        let key = BarcodeNormalizer.key(code)
        let customs = try context.fetch(FetchDescriptor<CustomFood>(
            predicate: #Predicate<CustomFood> { $0.deletedAt == nil && $0.barcode != nil }))
        if let custom = customs.first(where: { $0.barcode.map(BarcodeNormalizer.key) == key }) {
            return FoodItem(custom: custom)
        }
        let foods = try context.fetch(FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.barcode != nil }))
        return foods.first(where: { $0.barcode.map(BarcodeNormalizer.key) == key }).map(FoodItem.init(food:))
    }

    /// Stores an Open Food Facts / USDA result locally so it appears in Recent and works offline.
    @discardableResult
    func cache(_ item: FoodItem) -> Food? {
        guard item.source == "off" || item.source == "usda" else { return nil }
        let id = item.id
        if let existing = try? context.fetch(FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.id == id })).first {
            existing.update(from: item)
            return existing
        }
        let food = Food(item: item)
        context.insert(food)
        return food
    }

    func markUsed(_ item: FoodItem, at date: Date = .now) {
        let id = item.id
        if let uuid = UUID(uuidString: id),
           let custom = try? context.fetch(FetchDescriptor<CustomFood>(predicate: #Predicate<CustomFood> { $0.id == uuid })).first {
            custom.lastUsedAt = date
        } else if let food = try? context.fetch(FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.id == id })).first {
            food.lastUsedAt = date
        }
    }
}
