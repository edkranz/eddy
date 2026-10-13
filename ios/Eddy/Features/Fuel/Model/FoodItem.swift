import Foundation

/// Sendable view of any food: AFCD/OFF/USDA `Food`, `CustomFood`, or an online result.
struct FoodItem: Identifiable, Hashable, Sendable {
    var id: String
    var source: String
    var name: String
    var brand: String?
    var barcode: String?
    var proteinPer100g: Double
    var kcalPer100g: Double?
    var servings: [FoodServing]
    /// How well the food matches the search that found it (`FoodRanker`, or the server's ranking); nil outside a search.
    var confidence: Confidence?
    /// Why a match is low confidence ("name lacks \"jasmine\"", "looks like a mixed dish…").
    var warning: String?

    enum Confidence: String, Hashable, Sendable {
        case high, low
    }

    init(id: String, source: String, name: String, brand: String?, barcode: String?,
         proteinPer100g: Double, kcalPer100g: Double?, servings: [FoodServing],
         confidence: Confidence? = nil, warning: String? = nil) {
        self.id = id
        self.source = source
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.proteinPer100g = proteinPer100g
        self.kcalPer100g = kcalPer100g
        self.servings = servings
        self.confidence = confidence
        self.warning = warning
    }

    init(food: Food) {
        self.init(id: food.id, source: food.source, name: food.name, brand: food.brand, barcode: food.barcode,
                  proteinPer100g: food.proteinPer100g, kcalPer100g: food.kcalPer100g, servings: food.servings)
    }

    init(custom: CustomFood) {
        self.init(id: custom.id.wireString, source: "custom", name: custom.name, brand: custom.brand,
                  barcode: custom.barcode, proteinPer100g: custom.proteinPer100g, kcalPer100g: custom.kcalPer100g,
                  servings: custom.servings)
    }

    init(dto: FoodDTO) {
        self.init(id: dto.id, source: dto.source, name: dto.name, brand: dto.brand, barcode: dto.barcode,
                  proteinPer100g: dto.proteinPer100g, kcalPer100g: dto.kcalPer100g, servings: dto.servings,
                  confidence: dto.confidence.flatMap(Confidence.init(rawValue:)), warning: dto.warning)
    }

    var displayName: String { brand.map { "\(name) (\($0))" } ?? name }

    var sourceLabel: String {
        switch source {
        case "afcd": "AFCD"
        case "off": "Open Food Facts"
        case "usda": "USDA"
        case "custom": "Custom"
        default: source
        }
    }

    var proteinLabel: String {
        "\(NumberText.short(proteinPer100g, maxFractionDigits: 1)) g protein / 100 g"
    }
}

extension Food {
    convenience init(dto: FoodDTO) {
        self.init(id: dto.id, source: dto.source, name: dto.name, brand: dto.brand, barcode: dto.barcode,
                  proteinPer100g: dto.proteinPer100g, kcalPer100g: dto.kcalPer100g, servings: dto.servings,
                  refVersion: dto.refVersion)
    }

    convenience init(item: FoodItem) {
        self.init(id: item.id, source: item.source, name: item.name, brand: item.brand, barcode: item.barcode,
                  proteinPer100g: item.proteinPer100g, kcalPer100g: item.kcalPer100g, servings: item.servings)
    }

    func update(from dto: FoodDTO) {
        update(from: FoodItem(dto: dto))
        refVersion = dto.refVersion ?? refVersion
    }

    func update(from item: FoodItem) {
        source = item.source
        name = item.name
        brand = item.brand
        barcode = item.barcode
        proteinPer100g = item.proteinPer100g
        kcalPer100g = item.kcalPer100g
        servings = item.servings
        searchKey = FoodText.searchKey(name: item.name, brand: item.brand)
    }
}
