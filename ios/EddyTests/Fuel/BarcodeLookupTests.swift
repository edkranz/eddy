import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct BarcodeLookupTests {
    @Test func localCustomFoodWinsWithoutCallingTheAPI() async throws {
        let (_, context) = try FuelTestSupport.make()
        let mine = CustomFood(name: "Mine", barcode: "093000000013", proteinPer100g: 30)
        context.insert(mine)
        let lookup = BarcodeLookup(catalog: FoodCatalog(context: context), api: StubFoodsAPI(barcodeResult: .failure(StubError())))
        #expect(await lookup.lookup("0093000000013") == .found(FoodItem(custom: mine)))
    }

    @Test func onlineHitIsCachedForOfflineRescans() async throws {
        let (_, context) = try FuelTestSupport.make()
        let bar = FoodItem.sample("off-5000159484695", "Twix", source: "off", barcode: "5000159484695", protein: 4.6)
        let catalog = FoodCatalog(context: context)
        let lookup = BarcodeLookup(catalog: catalog, api: StubFoodsAPI(barcodeResult: .success(bar)))
        #expect(await lookup.lookup("5000159484695") == .found(bar))
        #expect(try catalog.item(barcode: "5000159484695")?.id == "off-5000159484695")
    }

    @Test func missFailureAndInvalidInput() async throws {
        let (_, context) = try FuelTestSupport.make()
        let catalog = FoodCatalog(context: context)
        #expect(await BarcodeLookup(catalog: catalog, api: StubFoodsAPI()).lookup("9300000000017") == .notFound(code: "9300000000017"))
        guard case .failed(let code, _) = await BarcodeLookup(catalog: catalog, api: StubFoodsAPI(barcodeResult: .failure(StubError()))).lookup("9300000000024") else {
            Issue.record("expected failure")
            return
        }
        #expect(code == "9300000000024")
        #expect(await BarcodeLookup(catalog: catalog, api: StubFoodsAPI()).lookup("12ab") == .invalid)
    }
}
