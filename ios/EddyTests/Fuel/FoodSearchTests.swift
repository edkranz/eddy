import Foundation
import Testing
@testable import Eddy

struct FoodSearchTests {
    @Test func mergeKeepsLocalFirstAndDedupesByIdAndBarcode() {
        let local = [FoodItem.sample("afcd-a", "Apple"), .sample("c-1", "Bar", source: "custom", barcode: "0093000000013")]
        let online = [
            FoodItem.sample("afcd-a", "Apple dup"),
            .sample("off-093000000013", "Bar online", source: "off", barcode: "093000000013"),
            .sample("usda-9", "Banana", source: "usda"),
        ]
        #expect(FoodSearchMerger.merge(local: local, online: online).map(\.id) == ["afcd-a", "c-1", "usda-9"])
        #expect(FoodSearchMerger.merge(local: local, online: online, limit: 1).map(\.id) == ["afcd-a"])
    }

    @Test func liveAPISearchSendsQueryAndDecodes() async throws {
        let api = LiveFoodsAPI { path, query in
            guard path == "/v1/foods/search", query == [URLQueryItem(name: "q", value: "greek yoghurt")] else { throw StubError() }
            return Data(#"{"foods":[{"id":"off-1","source":"off","name":"Greek","brand":"Chobani","barcode":"1","protein_per_100g":9.5,"kcal_per_100g":60,"servings":[]}]}"#.utf8)
        }
        let foods = try await api.search("greek yoghurt")
        #expect(foods == [FoodItem(id: "off-1", source: "off", name: "Greek", brand: "Chobani", barcode: "1",
                                   proteinPer100g: 9.5, kcalPer100g: 60, servings: [])])
    }

    @Test func liveAPIBarcodeHandlesNullAndRejectsBadCodesWithoutCalling() async throws {
        let api = LiveFoodsAPI { path, _ in
            guard path == "/v1/foods/barcode/9300000000017" else { throw StubError() }
            return Data(#"{"food":null}"#.utf8)
        }
        #expect(try await api.barcode(" 9300000000017 ") == nil)
        await #expect(throws: FoodsAPIError.invalidBarcode) { try await api.barcode("12ab") }
    }

    @Test func rankerMatchesTheBackendRules() {
        #expect(FoodRanker.tokenize("50%_\"bar:(x)") == ["50", "bar"])
        #expect(FoodRanker.tokenize("Crème  Brûlée") == ["creme", "brulee"])
        #expect(FoodRanker.tokenize("eggs") == ["egg"])
        #expect(FoodRanker.tokenize("Tomatoes berries apples") == ["tomato", "berr", "appl"])
        #expect(FoodRanker.tokenize("grass oats") == ["grass", "oat"])
        let items = [
            FoodItem.sample("soup", "Soup, chicken & corn, commercial, prepared"),
            .sample("raw", "Chicken, breast, lean flesh, raw"),
            .sample("bake", "Chicken, breast, lean flesh, baked, no added fat"),
        ]
        #expect(FoodRanker.rank("chicken breast", items).map(\.id) == ["raw", "bake"])
    }

    @Test func barcodeNormalizer() {
        #expect(BarcodeNormalizer.normalize(" 9300633603628 ") == "9300633603628")
        #expect(BarcodeNormalizer.normalize("1234567") == nil)
        #expect(BarcodeNormalizer.normalize("93006336O3628") == nil)
        #expect(BarcodeNormalizer.key("0888849000029") == BarcodeNormalizer.key("888849000029"))
    }
}
