import Foundation
import SwiftData

/// AFCD reference rows and cached Open Food Facts / USDA rows. Never synced (contracts §0 item 11).
@Model
final class Food {
    @Attribute(.unique) var id: String
    var source: String
    var name: String
    var brand: String?
    var barcode: String?
    var proteinPer100g: Double
    var kcalPer100g: Double?
    var servingsData: Data
    var refVersion: Int?
    var searchKey: String
    /// Local only: drives "Recent" in search. Cleared on sign-out.
    var lastUsedAt: Date?

    init(id: String, source: String, name: String, brand: String? = nil, barcode: String? = nil,
         proteinPer100g: Double, kcalPer100g: Double? = nil, servings: [FoodServing] = [], refVersion: Int? = nil) {
        self.id = id
        self.source = source
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.proteinPer100g = proteinPer100g
        self.kcalPer100g = kcalPer100g
        self.servingsData = JSONBlob.encode(servings)
        self.refVersion = refVersion
        self.searchKey = FoodText.searchKey(name: name, brand: brand)
        self.lastUsedAt = nil
    }

    var servings: [FoodServing] {
        get { JSONBlob.decode([FoodServing].self, servingsData) ?? [] }
        set { servingsData = JSONBlob.encode(newValue) }
    }
}
