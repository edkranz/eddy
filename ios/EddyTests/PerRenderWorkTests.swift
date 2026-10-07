import Foundation
import Testing
@testable import Eddy

/// perf: work views repeat on every redraw is done once.
@MainActor
struct PerRenderWorkTests {
    private let warningsJSON = Data(#"[{"code":"overlap","muscle_id":"chest","exercise_id":null,"message":"Chest is still recovering"}]"#.utf8)

    /// Today's plan card and "This week" read a plan's warnings on every redraw: decoded once per JSON.
    @Test func planWarningsDecodeOncePerJSON() {
        let plan = PlannedWorkout(date: "2026-10-07", name: "Push", docData: Data("{}".utf8), engineWarningsData: warningsJSON)
        #expect(plan.warnings.map(\.code) == ["overlap"])
        #expect(plan.warnings.count == 1)
        #expect(plan.warnings.first?.muscleId == "chest")
        #expect(plan.warningsDecodes == 1)

        plan.engineWarningsData = Data("[]".utf8)        // a sync brings new warnings
        #expect(plan.warnings.isEmpty)
        #expect(plan.warningsDecodes == 2)
        plan.engineWarningsData = Data("not json".utf8)
        #expect(plan.warnings.isEmpty)
        #expect(plan.warnings.isEmpty)
        #expect(plan.warningsDecodes == 3)
    }
}
