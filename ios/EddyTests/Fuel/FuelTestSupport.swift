import Foundation
import SwiftData
@testable import Eddy

@MainActor
enum FuelTestSupport {
    /// The app's full schema in memory. The container is also kept alive by `TestContainers`.
    static func make() throws -> (ModelContainer, ModelContext) {
        let container = try EddySchema.makeContainer(inMemory: true)
        TestContainers.keep(container)
        return (container, container.mainContext)
    }

    static let t0 = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21T13:33:20Z, whole seconds
}

struct StubError: Error, Equatable {}

struct StubFoodsAPI: FoodsAPI {
    var searchResult: Result<[FoodItem], StubError> = .success([])
    var barcodeResult: Result<FoodItem?, StubError> = .success(nil)

    func search(_ query: String) async throws -> [FoodItem] { try searchResult.get() }
    func barcode(_ code: String) async throws -> FoodItem? { try barcodeResult.get() }
}

extension FoodItem {
    static func sample(_ id: String, _ name: String, source: String = "afcd", brand: String? = nil,
                       barcode: String? = nil, protein: Double = 10, kcal: Double? = nil,
                       servings: [FoodServing] = []) -> FoodItem {
        FoodItem(id: id, source: source, name: name, brand: brand, barcode: barcode,
                 proteinPer100g: protein, kcalPer100g: kcal, servings: servings)
    }
}
