import Foundation
import SwiftData

extension AppModel {
    /// GET /v1/foods/search and /v1/foods/barcode/:code through the authenticated API client.
    var foodsAPI: any FoodsAPI {
        let api = self.api
        return LiveFoodsAPI(getData: { path, query in
            try await api.sendData(Endpoint(method: .get, path: path, query: query))
        })
    }

    /// Fuel mutations; every save pushes through M2's fire-and-forget sync.
    func fuelStore(_ context: ModelContext) -> FuelStore {
        FuelStore(context: context, onChange: { [weak self] in self?.requestSync() })
    }
}
