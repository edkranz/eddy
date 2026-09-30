import Testing
@testable import Eddy

/// Reconciliation R2: the equipment vocabulary shared with the backend and data build.
struct EquipmentCatalogTests {
    @Test func vocabularyMatchesReconciliationR2() {
        #expect(EquipmentCatalog.all == [
            "barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "bands", "medicine_ball",
            "exercise_ball", "foam_roller", "bench", "pull_up_bar", "dip_bars", "rings", "parallettes", "other",
        ])
    }

    @Test func parallettesHasATitle() {
        #expect(EquipmentCatalog.title("parallettes") == "Parallettes")
    }
}
