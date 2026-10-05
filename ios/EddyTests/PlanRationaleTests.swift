import Testing
@testable import Eddy

struct PlanRationaleTests {
    @Test func splitsParagraphsOnBlankAndSingleLineBreaks() {
        let text = "Chest is recovered.\n\nLegs are still sore, so no squats.\nKeep RIR 2.\n\n\n"
        #expect(PlanRationale.paragraphs(text) == ["Chest is recovered.", "Legs are still sore, so no squats.", "Keep RIR 2."])
    }

    @Test func trimsAndDropsEmptyText() {
        #expect(PlanRationale.paragraphs("  \n \n") == [])
        #expect(PlanRationale.paragraphs("  One line.  ") == ["One line."])
    }

    @Test func shortSingleParagraphNeedsNoMoreButton() {
        #expect(!PlanRationale.isLong("Chest is recovered and under its weekly target."))
    }

    @Test func longOrMultiParagraphTextCollapses() {
        #expect(PlanRationale.isLong("First.\n\nSecond."))
        #expect(PlanRationale.isLong(String(repeating: "word ", count: 30)))
    }
}
