import Foundation

protocol FoodsAPI: Sendable {
    func search(_ query: String) async throws -> [FoodItem]
    func barcode(_ code: String) async throws -> FoodItem?
}

enum FoodsAPIError: Error, Equatable {
    case invalidBarcode
}

/// Calls GET /v1/foods/search and /v1/foods/barcode/:code through an authenticated GET.
struct LiveFoodsAPI: FoodsAPI {
    let getData: @Sendable (_ path: String, _ query: [URLQueryItem]) async throws -> Data

    func search(_ query: String) async throws -> [FoodItem] {
        let data = try await getData("/v1/foods/search", [URLQueryItem(name: "q", value: query)])
        return try JSONDecoder().decode(FoodsSearchResponse.self, from: data).foods.map(FoodItem.init(dto:))
    }

    func barcode(_ code: String) async throws -> FoodItem? {
        guard let code = BarcodeNormalizer.normalize(code) else { throw FoodsAPIError.invalidBarcode }
        let data = try await getData("/v1/foods/barcode/\(code)", [])
        return try JSONDecoder().decode(FoodBarcodeResponse.self, from: data).food.map(FoodItem.init(dto:))
    }
}

enum FoodSearchMerger {
    /// Confident matches first (local, then online), then low-confidence ones the same way; each list keeps its own
    /// ranking. Deduped by id and by barcode key.
    static func merge(local: [FoodItem], online: [FoodItem], limit: Int = 50) -> [FoodItem] {
        var ids = Set<String>()
        var barcodes = Set<String>()
        var out: [FoodItem] = []
        let isLow = { (item: FoodItem) in item.confidence == .low }
        let ordered = local.filter { !isLow($0) } + online.filter { !isLow($0) } + local.filter(isLow) + online.filter(isLow)
        for item in ordered {
            if ids.contains(item.id) { continue }
            if let b = item.barcode, barcodes.contains(BarcodeNormalizer.key(b)) { continue }
            ids.insert(item.id)
            if let b = item.barcode { barcodes.insert(BarcodeNormalizer.key(b)) }
            out.append(item)
            if out.count >= limit { break }
        }
        return out
    }
}
