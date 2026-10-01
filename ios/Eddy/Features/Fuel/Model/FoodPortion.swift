import Foundation

/// Portion picker state for FoodDetailView.
struct FoodPortion: Equatable, Sendable {
    enum Unit: Hashable, Sendable {
        case serving(Int)
        case grams
    }

    var unit: Unit
    var count: Double = 1
    var gramsText: String = "100"

    static func initial(for item: FoodItem) -> FoodPortion {
        FoodPortion(unit: item.servings.isEmpty ? .grams : .serving(0))
    }

    func grams(for item: FoodItem) -> Double? {
        switch unit {
        case .grams:
            guard let g = DecimalInput.parse(gramsText), g > 0, g <= 5000 else { return nil }
            return g
        case .serving(let index):
            guard item.servings.indices.contains(index), count > 0 else { return nil }
            return ProteinMath.round1(item.servings[index].grams * count)
        }
    }

    func protein(for item: FoodItem) -> Double? {
        grams(for: item).map { ProteinMath.protein(per100g: item.proteinPer100g, grams: $0) }
    }
}
