import Foundation
import SwiftData

enum FuelError: Error, Equatable {
    case invalidProtein, invalidGrams, invalidName, emptyMeal, invalidBarcode

    var message: String {
        switch self {
        case .invalidProtein: "Protein must be 0–100 g per 100 g (up to 500 g for a quick add)."
        case .invalidGrams: "Enter grams above 0."
        case .invalidName: "Enter a name."
        case .emptyMeal: "Pick at least one item."
        case .invalidBarcode: "A barcode is 8–14 digits."
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct CustomFoodDraft: Equatable, Sendable {
    var name = ""
    var brand = ""
    var barcode = ""
    var proteinText = ""
    var servingLabel = ""
    var servingGramsText = ""
    var perServing = false

    struct Valid: Equatable, Sendable {
        var name: String
        var brand: String?
        var barcode: String?
        var proteinPer100g: Double
        var servings: [FoodServing]
    }

    init() {}

    init(food: CustomFood) {
        name = food.name
        brand = food.brand ?? ""
        barcode = food.barcode ?? ""
        proteinText = NumberText.short(food.proteinPer100g, maxFractionDigits: 1)
        if let serving = food.servings.first {
            servingLabel = serving.label
            servingGramsText = NumberText.short(serving.grams, maxFractionDigits: 1)
        }
    }

    func validate() throws -> Valid {
        let name = self.name.trimmed
        guard !name.isEmpty, name.count <= 200 else { throw FuelError.invalidName }
        var code: String?
        if !barcode.trimmed.isEmpty {
            guard let normalized = BarcodeNormalizer.normalize(barcode) else { throw FuelError.invalidBarcode }
            code = normalized
        }
        let servingGrams = DecimalInput.parse(servingGramsText).flatMap { $0 > 0 ? $0 : nil }
        guard let protein = DecimalInput.parse(proteinText) else { throw FuelError.invalidProtein }
        let per100: Double
        if perServing {
            guard let servingGrams else { throw FuelError.invalidGrams }
            per100 = protein * 100 / servingGrams
        } else {
            per100 = protein
        }
        guard per100 <= 100 else { throw FuelError.invalidProtein }
        let servings = servingGrams.map { [FoodServing(label: servingLabel.trimmed.isEmpty ? "1 serving" : servingLabel.trimmed, grams: $0)] } ?? []
        return Valid(name: name, brand: brand.trimmed.isEmpty ? nil : brand.trimmed, barcode: code,
                     proteinPer100g: (per100 * 100).rounded() / 100, servings: servings)
    }
}

/// All Fuel mutations. Every save requests a sync (spec §6: sync after logging food).
@MainActor
final class FuelStore {
    let context: ModelContext
    private let onChange: @MainActor () -> Void

    init(context: ModelContext, onChange: @escaping @MainActor () -> Void = {}) {
        self.context = context
        self.onChange = onChange
    }

    var catalog: FoodCatalog { FoodCatalog(context: context) }

    @discardableResult
    func quickAdd(proteinG: Double, note: String?, at: Date = .now) throws -> FoodLog {
        guard proteinG > 0, proteinG <= 500 else { throw FuelError.invalidProtein }
        let label = note?.trimmed
        let log = FoodLog(at: at, proteinG: ProteinMath.round1(proteinG), note: (label?.isEmpty ?? true) ? "Quick add" : label)
        Breadcrumbs.add(.action, "Food quick-added")
        context.insert(log)
        try save()
        return log
    }

    @discardableResult
    func log(_ item: FoodItem, grams: Double, at: Date = .now) throws -> FoodLog {
        guard grams > 0, grams <= 5000 else { throw FuelError.invalidGrams }
        catalog.cache(item)
        catalog.markUsed(item, at: at)
        Breadcrumbs.add(.action, "Food logged: \(item.id)")
        let log = FoodLog(at: at, foodId: item.id, grams: grams,
                          proteinG: ProteinMath.protein(per100g: item.proteinPer100g, grams: grams),
                          kcal: item.kcalPer100g.map { ($0 * grams / 100).rounded() }, note: item.displayName)
        context.insert(log)
        try save()
        return log
    }

    /// Rescales protein (and kcal) by the gram ratio, so it works even when the food is not on this device.
    func update(_ log: FoodLog, grams: Double) throws {
        guard grams > 0, grams <= 5000 else { throw FuelError.invalidGrams }
        if let old = log.grams, old > 0 {
            let ratio = grams / old
            log.proteinG = ProteinMath.round1(log.proteinG * ratio)
            log.kcal = log.kcal.map { ($0 * ratio).rounded() }
        }
        log.grams = grams
        log.touch()
        try save()
    }

    func update(_ log: FoodLog, proteinG: Double) throws {
        guard proteinG >= 0, proteinG <= 500 else { throw FuelError.invalidProtein }
        log.proteinG = ProteinMath.round1(proteinG)
        log.touch()
        try save()
    }

    func delete(_ log: FoodLog) throws {
        log.markDeleted()
        try save()
    }

    @discardableResult
    func saveMeal(name: String, from logs: [FoodLog]) throws -> SavedMeal {
        let name = name.trimmed
        guard !name.isEmpty else { throw FuelError.invalidName }
        let items = logs.filter { $0.deletedAt == nil }.map {
            SavedMealItem(foodId: $0.foodId, name: $0.displayTitle, grams: $0.grams, proteinG: $0.proteinG, kcal: $0.kcal)
        }
        guard !items.isEmpty else { throw FuelError.emptyMeal }
        let meal = SavedMeal(name: name, items: items)
        context.insert(meal)
        try save()
        return meal
    }

    @discardableResult
    func logMeal(_ meal: SavedMeal, at: Date = .now) throws -> [FoodLog] {
        Breadcrumbs.add(.action, "Meal logged")
        let logs = meal.items.map {
            FoodLog(at: at, foodId: $0.foodId, grams: $0.grams, proteinG: $0.proteinG, kcal: $0.kcal, note: $0.name)
        }
        logs.forEach { context.insert($0) }
        try save()
        return logs
    }

    func deleteMeal(_ meal: SavedMeal) throws {
        meal.markDeleted()
        try save()
    }

    @discardableResult
    func saveCustomFood(_ existing: CustomFood?, draft: CustomFoodDraft) throws -> CustomFood {
        let valid = try draft.validate()
        let food: CustomFood
        if let existing {
            food = existing
            food.name = valid.name
            food.brand = valid.brand
            food.barcode = valid.barcode
            food.proteinPer100g = valid.proteinPer100g
            food.servings = valid.servings
            food.refreshSearchKey()
            food.touch()
        } else {
            food = CustomFood(name: valid.name, brand: valid.brand, barcode: valid.barcode,
                              proteinPer100g: valid.proteinPer100g, servings: valid.servings)
            context.insert(food)
        }
        try save()
        return food
    }

    /// The live logs of local `day` ("YYYY-MM-DD" in `timeZone`), newest first; none for a key that is not a day.
    func logs(on day: String, timeZone: TimeZone) throws -> [FoodLog] {
        guard let interval = FuelDay.interval(of: day, timeZone: timeZone) else { return [] }
        let start = interval.start
        let end = interval.end
        return try context.fetch(FetchDescriptor<FoodLog>(
            predicate: #Predicate<FoodLog> { $0.deletedAt == nil && $0.at >= start && $0.at < end },
            sortBy: [SortDescriptor(\.at, order: .reverse)]
        ))
    }

    private func save() throws {
        try context.save()
        onChange()
    }
}
