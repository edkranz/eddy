import Foundation

enum BarcodeLookupOutcome: Equatable, Sendable {
    case found(FoodItem)
    case notFound(code: String)
    case failed(code: String, message: String)
    case invalid
}

@MainActor
struct BarcodeLookup {
    let catalog: FoodCatalog
    let api: any FoodsAPI

    /// Local (custom, cached, AFCD) first so re-scans work offline; then the Worker (D1 cache → OFF → USDA).
    func lookup(_ raw: String) async -> BarcodeLookupOutcome {
        guard let code = BarcodeNormalizer.normalize(raw) else { return .invalid }
        if let local = try? catalog.item(barcode: code) { return .found(local) }
        do {
            guard let item = try await api.barcode(code) else { return .notFound(code: code) }
            catalog.cache(item)
            return .found(item)
        } catch {
            return .failed(code: code, message: "Couldn’t look up \(code). Check your connection, or add it as a custom food.")
        }
    }
}
