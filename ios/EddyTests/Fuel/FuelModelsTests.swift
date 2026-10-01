import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct FuelModelsTests {
    @Test func foodLogRoundTripsThroughARow() throws {
        let (_, context) = try FuelTestSupport.make()
        let log = FoodLog(at: FuelTestSupport.t0, foodId: "afcd-f003729", grams: 100, proteinG: 12.6, kcal: 127, note: "Egg, chicken, whole, raw")
        context.insert(log)
        let row = log.toRow()
        #expect(Set(row.keys) == ["id", "at", "food_id", "grams", "protein_g", "kcal", "note", "created_at", "updated_at", "deleted_at"])
        #expect(row["id"] == .string(log.id.uuidString.lowercased()))
        #expect(row["protein_g"] == .number(12.6))
        #expect(row["deleted_at"] == .null)

        let (_, other) = try FuelTestSupport.make()
        var pulled = row
        pulled["server_seq"] = .number(42)
        try FoodLog.apply(row: pulled, in: other)
        let stored = try #require(try other.fetch(FetchDescriptor<FoodLog>()).first)
        #expect(stored.id == log.id)
        #expect(stored.foodId == "afcd-f003729")
        #expect(stored.proteinG == 12.6)
        #expect(stored.at == FuelTestSupport.t0)
        #expect(stored.serverSeq == 42)
        #expect(stored.needsSync == false)
        #expect(stored.displayTitle == "Egg, chicken, whole, raw")
    }

    @Test func applyKeepsANewerUnsyncedLocalEdit() throws {
        let (_, context) = try FuelTestSupport.make()
        let log = FoodLog(at: FuelTestSupport.t0, proteinG: 30, note: "Local", now: FuelTestSupport.t0.addingTimeInterval(60))
        context.insert(log)
        var incoming = log.toRow()
        incoming["note"] = .string("Server")
        incoming["updated_at"] = .string(ISO8601.string(from: FuelTestSupport.t0))
        try FoodLog.apply(row: incoming, in: context)
        #expect(log.note == "Local")
        #expect(log.needsSync == true)
    }

    @Test func applyOverwritesWhenIncomingIsNewer() throws {
        let (_, context) = try FuelTestSupport.make()
        let log = FoodLog(at: FuelTestSupport.t0, proteinG: 30, note: "Local", now: FuelTestSupport.t0)
        context.insert(log)
        var incoming = log.toRow()
        incoming["protein_g"] = .number(35)
        incoming["deleted_at"] = .string(ISO8601.string(from: FuelTestSupport.t0.addingTimeInterval(120)))
        incoming["updated_at"] = .string(ISO8601.string(from: FuelTestSupport.t0.addingTimeInterval(120)))
        try FoodLog.apply(row: incoming, in: context)
        #expect(log.proteinG == 35)
        #expect(log.deletedAt != nil)
        #expect(log.needsSync == false)
        #expect(log.displayTitle == "Local")
    }

    @Test func savedMealItemsSerialiseWithExplicitNulls() throws {
        let (_, context) = try FuelTestSupport.make()
        let items = [
            SavedMealItem(foodId: "afcd-f003729", name: "Egg", grams: 100, proteinG: 12.6, kcal: 127),
            SavedMealItem(foodId: nil, name: "Shake", grams: nil, proteinG: 30, kcal: nil),
        ]
        let meal = SavedMeal(name: "Breakfast", items: items)
        context.insert(meal)
        let row = meal.toRow()
        guard case .array(let array)? = row["items"], case .object(let second) = array[1] else {
            Issue.record("items is not an array of objects")
            return
        }
        #expect(second["food_id"] == .null)
        #expect(second["protein_g"] == .number(30))

        let (_, other) = try FuelTestSupport.make()
        try SavedMeal.apply(row: row, in: other)
        let stored = try #require(try other.fetch(FetchDescriptor<SavedMeal>()).first)
        #expect(stored.items == items)
        #expect(stored.totalProteinG == 42.6)
    }

    @Test func customFoodRoundTripsServingsAndSearchKey() throws {
        let (_, context) = try FuelTestSupport.make()
        let food = CustomFood(name: "Crème Protéine", brand: "Mine", barcode: "9300000000017", proteinPer100g: 25,
                              servings: [FoodServing(label: "1 bottle", grams: 350)])
        context.insert(food)
        #expect(food.searchKey == "creme proteine mine")
        let row = food.toRow()
        #expect(row["source"] == nil)
        #expect(row["ref_version"] == nil)
        #expect(row["servings"] == .array([.object(["label": .string("1 bottle"), "grams": .number(350)])]))

        let (_, other) = try FuelTestSupport.make()
        try CustomFood.apply(row: row, in: other)
        let stored = try #require(try other.fetch(FetchDescriptor<CustomFood>()).first)
        #expect(stored.servings == [FoodServing(label: "1 bottle", grams: 350)])
        #expect(stored.searchKey == "creme proteine mine")
        #expect(stored.needsSync == false)
    }

    @Test func dirtyRowsAreFetchedPerModel() throws {
        let (_, context) = try FuelTestSupport.make()
        context.insert(FoodLog(at: FuelTestSupport.t0, proteinG: 10))
        let clean = SavedMeal(name: "Clean", items: [])
        clean.needsSync = false
        context.insert(clean)
        context.insert(CustomFood(name: "Mine", proteinPer100g: 5))
        #expect(try FoodLog.fetchDirty(in: context).count == 1)
        #expect(try SavedMeal.fetchDirty(in: context).isEmpty)
        #expect(try CustomFood.fetchDirty(in: context).count == 1)
    }

    @Test func registryIncludesTheFuelTables() {
        let tables = Set(SyncRegistry.types.map { $0.tableName })
        #expect(tables.isSuperset(of: ["foods", "food_logs", "saved_meals"]))
        #expect(SyncRegistry.type(forTable: "foods") == CustomFood.self)
    }

    @Test func signOutWipesFuelRowsAndRecentsButKeepsTheFoodCatalog() throws {
        let (_, context) = try FuelTestSupport.make()
        let cached = Food(id: "off-9300000000017", source: "off", name: "Cached bar", proteinPer100g: 30)
        cached.lastUsedAt = FuelTestSupport.t0
        context.insert(cached)
        context.insert(CustomFood(name: "Mine", proteinPer100g: 5))
        context.insert(FoodLog(at: FuelTestSupport.t0, proteinG: 10))
        context.insert(SavedMeal(name: "Meal", items: []))
        try context.save()
        try LocalStore.wipeUserData(context)
        #expect(try context.fetchCount(FetchDescriptor<CustomFood>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<FoodLog>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<SavedMeal>()) == 0)
        let kept = try #require(try context.fetch(FetchDescriptor<Food>()).first)
        #expect(kept.lastUsedAt == nil)
    }
}
