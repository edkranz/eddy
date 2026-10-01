import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
final class ChangeCounter { var count = 0 }

@MainActor
struct FuelStoreTests {
    private func makeStore() throws -> (ModelContainer, FuelStore, ChangeCounter) {
        let (container, context) = try FuelTestSupport.make()
        let counter = ChangeCounter()
        return (container, FuelStore(context: context, onChange: { counter.count += 1 }), counter)
    }

    @Test func quickAddCreatesADirtyLogAndRequestsSync() throws {
        let (container, store, counter) = try makeStore()
        _ = container
        let log = try store.quickAdd(proteinG: 30.04, note: "  ")
        #expect(log.proteinG == 30)
        #expect(log.displayTitle == "Quick add")
        #expect(log.needsSync)
        #expect(counter.count == 1)
        #expect(throws: FuelError.invalidProtein) { try store.quickAdd(proteinG: 0, note: nil) }
        #expect(throws: FuelError.invalidProtein) { try store.quickAdd(proteinG: 900, note: nil) }
    }

    @Test func loggingAnOnlineFoodCachesItAndSnapshotsTheName() throws {
        let (container, store, _) = try makeStore()
        _ = container
        let bar = FoodItem.sample("off-9300000000017", "Protein bar", source: "off", brand: "Zorb", protein: 33.3)
        let log = try store.log(bar, grams: 60)
        #expect(log.proteinG == 20)
        #expect(log.foodId == "off-9300000000017")
        #expect(log.note == "Protein bar (Zorb)")
        #expect(try store.catalog.item(id: "off-9300000000017") != nil)
        #expect(try store.catalog.recent().first?.id == "off-9300000000017")
        #expect(throws: FuelError.invalidGrams) { try store.log(bar, grams: 0) }
    }

    @Test func editingGramsRescalesProteinWithoutTheFood() throws {
        let (container, store, _) = try makeStore()
        _ = container
        let log = try store.log(.sample("afcd-x", "Chicken", protein: 22.5), grams: 100)
        try store.update(log, grams: 150)
        #expect(log.grams == 150)
        #expect(log.proteinG == 33.8)
        let quick = try store.quickAdd(proteinG: 20, note: "Shake")
        try store.update(quick, proteinG: 25)
        #expect(quick.proteinG == 25)
    }

    @Test func deleteTombstonesAndHidesFromToday() throws {
        let (container, store, _) = try makeStore()
        _ = container
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        let log = try store.quickAdd(proteinG: 20, note: nil)
        try store.delete(log)
        #expect(log.deletedAt != nil)
        #expect(log.needsSync)
        #expect(try store.todayLogs(now: .now, timeZone: sydney).isEmpty)
        #expect(try store.context.fetch(FetchDescriptor<FoodLog>()).count == 1)
    }

    @Test func savedMealsSnapshotAndLogInOneTap() throws {
        let (container, store, _) = try makeStore()
        _ = container
        let a = try store.log(.sample("afcd-egg", "Egg", protein: 12.6), grams: 100)
        let b = try store.quickAdd(proteinG: 30, note: "Shake")
        let meal = try store.saveMeal(name: " Breakfast ", from: [a, b])
        #expect(meal.name == "Breakfast")
        #expect(meal.items.map(\.proteinG) == [12.6, 30])
        let logged = try store.logMeal(meal)
        #expect(logged.map(\.proteinG) == [12.6, 30])
        #expect(logged.map(\.note) == ["Egg", "Shake"])
        #expect(throws: FuelError.invalidName) { try store.saveMeal(name: " ", from: [a]) }
        #expect(throws: FuelError.emptyMeal) { try store.saveMeal(name: "Empty", from: []) }
    }

    @Test func customFoodDraftSupportsPerServingEntry() throws {
        var draft = CustomFoodDraft()
        draft.name = "Home shake"
        draft.proteinText = "42"
        draft.servingLabel = "1 bottle"
        draft.servingGramsText = "350"
        draft.perServing = true
        let valid = try draft.validate()
        #expect(valid.proteinPer100g == 12)
        #expect(valid.servings == [FoodServing(label: "1 bottle", grams: 350)])

        var bad = draft
        bad.barcode = "12ab"
        #expect(throws: FuelError.invalidBarcode) { try bad.validate() }
        bad = draft
        bad.perServing = false
        bad.proteinText = "150"
        #expect(throws: FuelError.invalidProtein) { try bad.validate() }
    }

    @Test func saveCustomFoodCreatesThenEdits() throws {
        let (container, store, _) = try makeStore()
        _ = container
        var draft = CustomFoodDraft()
        draft.name = "Bar"
        draft.proteinText = "30"
        let food = try store.saveCustomFood(nil, draft: draft)
        #expect(food.needsSync)
        draft.name = "Better bar"
        let edited = try store.saveCustomFood(food, draft: draft)
        #expect(edited.id == food.id)
        #expect(edited.name == "Better bar")
        #expect(try store.catalog.search("better").first?.id == food.id.wireString)
    }
}
