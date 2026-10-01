import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct FoodCatalogTests {
    private func dto(_ id: String, _ name: String, protein: Double = 10) -> FoodDTO {
        FoodDTO(id: id, source: "afcd", name: name, proteinPer100g: protein, refVersion: 1)
    }

    @Test func importerInsertsThenUpdatesKeepingLastUsed() throws {
        let (_, context) = try FuelTestSupport.make()
        try FoodReferenceImporter.upsert([dto("afcd-f003729", "Egg, raw", protein: 12.6)], in: context)
        let egg = try #require(try context.fetch(FetchDescriptor<Food>()).first)
        egg.lastUsedAt = FuelTestSupport.t0
        try FoodReferenceImporter.upsert([dto("afcd-f003729", "Egg, chicken, whole, raw", protein: 12.6)], in: context)
        let all = try context.fetch(FetchDescriptor<Food>())
        #expect(all.count == 1)
        #expect(all[0].name == "Egg, chicken, whole, raw")
        #expect(all[0].searchKey == "egg, chicken, whole, raw")
        #expect(all[0].lastUsedAt == FuelTestSupport.t0)
    }

    @Test func searchRequiresAllTokensAndIncludesCustomFoods() throws {
        let (_, context) = try FuelTestSupport.make()
        try FoodReferenceImporter.upsert([
            dto("afcd-raw", "Chicken, breast, lean flesh, raw"),
            dto("afcd-soup", "Soup, chicken & corn, commercial"),
        ], in: context)
        let mine = CustomFood(name: "Chicken breast strips", proteinPer100g: 24)
        let gone = CustomFood(name: "Chicken breast old", proteinPer100g: 24)
        gone.deletedAt = .now
        context.insert(mine)
        context.insert(gone)
        let ids = try FoodCatalog(context: context).search("chicken breast").map(\.id)
        #expect(ids == [mine.id.wireString, "afcd-raw"])
    }

    @Test func searchIgnoresCaseAndAccents() throws {
        let (_, context) = try FuelTestSupport.make()
        try FoodReferenceImporter.upsert([dto("afcd-cf", "Crème fraîche")], in: context)
        #expect(try FoodCatalog(context: context).search("CREME").map(\.id) == ["afcd-cf"])
        #expect(try FoodCatalog(context: context).search("%").isEmpty)
    }

    @Test func barcodeLookupTreatsUpcAAndEan13AsEqual() throws {
        let (_, context) = try FuelTestSupport.make()
        let catalog = FoodCatalog(context: context)
        catalog.cache(.sample("off-0093000000013", "Upc bar", source: "off", barcode: "0093000000013"))
        #expect(try catalog.item(barcode: "093000000013")?.id == "off-0093000000013")
        let mine = CustomFood(name: "Mine", barcode: "093000000013", proteinPer100g: 30)
        context.insert(mine)
        #expect(try catalog.item(barcode: "0093000000013")?.id == mine.id.wireString)
        #expect(try catalog.item(barcode: "9999999999999") == nil)
    }

    @Test func recentOrdersByLastUse() throws {
        let (_, context) = try FuelTestSupport.make()
        let catalog = FoodCatalog(context: context)
        try FoodReferenceImporter.upsert([dto("afcd-a", "Apple"), dto("afcd-b", "Banana"), dto("afcd-c", "Cherry")], in: context)
        catalog.markUsed(.sample("afcd-a", "Apple"), at: FuelTestSupport.t0)
        catalog.markUsed(.sample("afcd-c", "Cherry"), at: FuelTestSupport.t0.addingTimeInterval(60))
        #expect(try catalog.recent().map(\.id).prefix(2) == ["afcd-c", "afcd-a"])
        #expect(try !catalog.recent().map(\.id).contains("afcd-b"))
    }

    @Test func cacheStoresOnlineFoodsOnceAndIgnoresOthers() throws {
        let (_, context) = try FuelTestSupport.make()
        let catalog = FoodCatalog(context: context)
        catalog.cache(.sample("off-1", "Bar v1", source: "off"))
        catalog.cache(.sample("off-1", "Bar v2", source: "off"))
        #expect(catalog.cache(.sample("afcd-x", "X")) == nil)
        let foods = try context.fetch(FetchDescriptor<Food>())
        #expect(foods.map(\.name) == ["Bar v2"])
        #expect(try catalog.item(id: "off-1")?.source == "off")
    }

    @Test func foodDTODecodesSnakeAndCamelKeys() throws {
        let snake = #"{"id":"afcd-f1","source":"afcd","name":"A","brand":null,"barcode":null,"protein_per_100g":12.5,"kcal_per_100g":null,"servings":[{"label":"1 cup","grams":240}],"ref_version":3}"#
        let camel = #"{"id":"afcd-f1","source":"afcd","name":"A","proteinPer100g":12.5,"refVersion":3}"#
        let a = try JSONDecoder().decode(FoodDTO.self, from: Data(snake.utf8))
        let b = try JSONDecoder().decode(FoodDTO.self, from: Data(camel.utf8))
        #expect(a.proteinPer100g == 12.5 && a.refVersion == 3 && a.servings == [FoodServing(label: "1 cup", grams: 240)])
        #expect(b.proteinPer100g == 12.5 && b.refVersion == 3 && b.servings.isEmpty)
    }
}
