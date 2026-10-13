import Foundation

/// Food wire object (contracts §0.4). Accepts snake_case keys, and camelCase keys when the caller's decoder
/// uses `.convertFromSnakeCase` (ReferenceLoader's decoder belongs to M1).
struct FoodDTO: Decodable, Hashable, Sendable {
    var id: String
    var source: String
    var name: String
    var brand: String?
    var barcode: String?
    var proteinPer100g: Double
    var kcalPer100g: Double?
    var servings: [FoodServing]
    var refVersion: Int?
    /// Search results only: "high" or "low", and why a match is low (backend rank.ts).
    var confidence: String?
    var warning: String?

    init(id: String, source: String, name: String, brand: String? = nil, barcode: String? = nil,
         proteinPer100g: Double, kcalPer100g: Double? = nil, servings: [FoodServing] = [], refVersion: Int? = nil) {
        self.id = id
        self.source = source
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.proteinPer100g = proteinPer100g
        self.kcalPer100g = kcalPer100g
        self.servings = servings
        self.refVersion = refVersion
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func key(_ snake: String, _ camel: String) -> Key { c.contains(Key(snake)) ? Key(snake) : Key(camel) }
        id = try c.decode(String.self, forKey: Key("id"))
        source = try c.decode(String.self, forKey: Key("source"))
        name = try c.decode(String.self, forKey: Key("name"))
        brand = try c.decodeIfPresent(String.self, forKey: Key("brand"))
        barcode = try c.decodeIfPresent(String.self, forKey: Key("barcode"))
        proteinPer100g = try c.decode(Double.self, forKey: key("protein_per_100g", "proteinPer100g"))
        kcalPer100g = try c.decodeIfPresent(Double.self, forKey: key("kcal_per_100g", "kcalPer100g"))
        servings = try c.decodeIfPresent([FoodServing].self, forKey: Key("servings")) ?? []
        refVersion = try c.decodeIfPresent(Int.self, forKey: key("ref_version", "refVersion"))
        confidence = try c.decodeIfPresent(String.self, forKey: Key("confidence"))
        warning = try c.decodeIfPresent(String.self, forKey: Key("warning"))
    }
}

struct FoodsSearchResponse: Decodable, Sendable {
    var foods: [FoodDTO]
}

struct FoodBarcodeResponse: Decodable, Sendable {
    var food: FoodDTO?
}
