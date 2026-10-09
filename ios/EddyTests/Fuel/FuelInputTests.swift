import Testing
@testable import Eddy

struct FuelInputTests {
    @Test func decimalInputAcceptsCommaAndDot() {
        #expect(DecimalInput.parse("12.5") == 12.5)
        #expect(DecimalInput.parse(" 12,5 ") == 12.5)
        #expect(DecimalInput.parse("") == nil)
        #expect(DecimalInput.parse("abc") == nil)
        #expect(DecimalInput.parse("-3") == nil)
        #expect(NumberText.short(12, maxFractionDigits: 1) == "12")
        // Display is POSIX in every region (`NumberText.short`); parsing takes either separator.
        #expect(NumberText.short(12.26, maxFractionDigits: 1) == "12.3")
        #expect(DecimalInput.parse(NumberText.short(12.5, maxFractionDigits: 1)) == 12.5)
    }

    @Test func portionDefaultsToFirstServingOrGrams() {
        let bar = FoodItem.sample("off-1", "Bar", source: "off", protein: 35, servings: [FoodServing(label: "1 bar", grams: 60)])
        let egg = FoodItem.sample("afcd-egg", "Egg", protein: 12.6)
        #expect(FoodPortion.initial(for: bar).unit == .serving(0))
        #expect(FoodPortion.initial(for: egg).unit == .grams)
    }

    @Test func portionComputesGramsAndProtein() {
        let bar = FoodItem.sample("off-1", "Bar", source: "off", protein: 35, servings: [FoodServing(label: "1 bar", grams: 60)])
        var portion = FoodPortion.initial(for: bar)
        portion.count = 1.5
        #expect(portion.grams(for: bar) == 90)
        #expect(portion.protein(for: bar) == 31.5)
        portion.unit = .grams
        portion.gramsText = "45,5"
        #expect(portion.grams(for: bar) == 45.5)
        portion.gramsText = "0"
        #expect(portion.grams(for: bar) == nil)
        portion.unit = .serving(3)
        #expect(portion.grams(for: bar) == nil)
    }
}
