import Foundation
import Testing
@testable import Eddy

@Suite struct RoutineTemplateCatalogTests {
    @Test func bundledCatalogHasTheFiveMobilityTemplates() {
        let templates = RoutineTemplateCatalog.loadBundled()
        #expect(templates.map(\.id) == [
            "morning-10-min-mobility", "hip-opener-10-min", "post-leg-day-cooldown", "hips-hamstrings-splits-prep", "shoulders-t-spine",
        ])
        // Their (now ignored) `guided: true` still decodes.
        #expect(templates.allSatisfy { $0.doc.guided == true && !$0.doc.blocks.isEmpty })
        #expect(templates.first?.focusMuscles.contains("hamstrings") == true)
    }

    @Test func missingKeyDecodesToEmpty() throws {
        #expect(try RoutineTemplateCatalog.decode(Data(#"{"version": 3, "exercises": []}"#.utf8)).isEmpty)
    }

    @Test func trainingStateMuscleDecodesStretchMinutes() throws {
        let with = #"{"id":"hamstrings","recovery_pct":92.5,"ready_at":null,"weekly_hard_sets":6,"target_min":10,"target_max":20,"stretch_min_7d":4.5}"#
        let without = #"{"id":"chest","recovery_pct":80,"ready_at":null,"weekly_hard_sets":12,"target_min":10,"target_max":20}"#
        #expect(try JSONDecoder().decode(TrainingState.MuscleState.self, from: Data(with.utf8)).stretchMin7d == 4.5)
        #expect(try JSONDecoder().decode(TrainingState.MuscleState.self, from: Data(without.utf8)).stretchMin7d == nil)
    }
}
