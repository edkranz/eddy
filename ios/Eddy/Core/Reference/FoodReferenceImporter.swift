import Foundation
import SwiftData

enum FoodReferenceImporter {
    /// Upserts AFCD reference foods from reference.json or /v1/reference. Keeps the local-only lastUsedAt.
    static func upsert(_ foods: [FoodDTO], in context: ModelContext) throws {
        guard !foods.isEmpty else { return }
        let existing = try context.fetch(FetchDescriptor<Food>(predicate: #Predicate<Food> { $0.source == "afcd" }))
        var byId: [String: Food] = [:]
        for food in existing { byId[food.id] = food }
        for dto in foods {
            if let food = byId[dto.id] {
                food.update(from: dto)
            } else {
                let food = Food(dto: dto)
                context.insert(food)
                byId[dto.id] = food
            }
        }
    }
}
