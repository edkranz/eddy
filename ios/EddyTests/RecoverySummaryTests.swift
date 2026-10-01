import Foundation
import Testing
@testable import Eddy

struct RecoverySummaryTests {
    private func m(_ id: String, _ pct: Double, weekly: Double = 0) -> TrainingState.MuscleState {
        .init(id: id, recoveryPct: pct, readyAt: nil, weeklyHardSets: weekly, targetMin: 10, targetMax: 20, stretchMin7d: nil)
    }

    @Test func headline() {
        #expect(RecoverySummary.headline([]) == "No recovery data yet")
        #expect(RecoverySummary.headline([m("chest", 95), m("quads", 50), m("lats", 90)]) == "2 of 3 muscles ready")
    }
    @Test func mostFatigued() {
        let names = ["quads": "Quads", "chest": "Chest"]
        #expect(RecoverySummary.mostFatigued([m("chest", 80), m("quads", 50), m("lats", 95)], names: names) == ["Quads", "Chest"])
    }
    @Test func weeklyAndReady() {
        #expect(RecoverySummary.weeklyText(m("triceps", 90, weekly: 1.5)) == "1.5 of 10–20 hard sets")
        #expect(RecoverySummary.readyText(nil) == "Ready now")
    }
    @Test func numberText() {
        #expect(NumberText.short(3) == "3")
        #expect(NumberText.short(0.25) == "0.25")
        #expect(NumberText.short(102.5) == "102.5")
    }
}
