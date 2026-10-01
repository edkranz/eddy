import Foundation

struct FoodServing: Codable, Hashable, Sendable {
    var label: String
    var grams: Double
}

/// One saved-meal line (contracts §0 item 9). Nil values are written as JSON null, not omitted.
struct SavedMealItem: Codable, Hashable, Sendable {
    var foodId: String?
    var name: String
    var grams: Double?
    var proteinG: Double
    var kcal: Double?

    enum CodingKeys: String, CodingKey {
        case foodId = "food_id", name, grams, proteinG = "protein_g", kcal
    }

    init(foodId: String?, name: String, grams: Double?, proteinG: Double, kcal: Double?) {
        self.foodId = foodId
        self.name = name
        self.grams = grams
        self.proteinG = proteinG
        self.kcal = kcal
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(foodId, forKey: .foodId)
        try c.encode(name, forKey: .name)
        try c.encode(grams, forKey: .grams)
        try c.encode(proteinG, forKey: .proteinG)
        try c.encode(kcal, forKey: .kcal)
    }
}

enum FoodText {
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    static func searchKey(name: String, brand: String?) -> String {
        fold([name, brand].compactMap { $0 }.joined(separator: " "))
    }
}

/// JSON-in-`Data` storage for small Codable arrays on SwiftData models.
enum JSONBlob {
    static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data("[]".utf8)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        try? JSONDecoder().decode(T.self, from: data)
    }
}
