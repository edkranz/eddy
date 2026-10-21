import Testing
@testable import Eddy

/// Reconciliation R2: the equipment vocabulary shared with the backend and data build.
struct EquipmentCatalogTests {
    @Test func vocabularyMatchesReconciliationR2() {
        #expect(EquipmentCatalog.all == [
            "barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "bands", "medicine_ball",
            "exercise_ball", "foam_roller", "bench", "pull_up_bar", "dip_bars", "rings", "parallettes", "squat_rack", "box",
            "back_extension_bench", "ghd", "landmine", "sled", "trap_bar", "suspension_trainer", "other",
        ])
    }

    @Test func catalogueHasTheNewEquipment() {
        let titles = [
            "squat_rack": "Squat rack", "box": "Box or step", "back_extension_bench": "Back extension bench",
            "ghd": "GHD", "landmine": "Landmine", "sled": "Sled", "trap_bar": "Trap bar",
            "suspension_trainer": "Suspension trainer",
        ]
        for (id, title) in titles {
            #expect(EquipmentCatalog.all.contains(id), "\(id)")
            #expect(EquipmentCatalog.title(id) == title, "\(id)")
        }
        #expect(EquipmentCatalog.detail("squat_rack") == "Squat or power rack")
        #expect(EquipmentCatalog.detail("box") == "Box, step or sturdy platform")
        #expect(EquipmentCatalog.detail("back_extension_bench") == "45° or 90° hyperextension bench")
        #expect(EquipmentCatalog.detail("ghd") == "Glute-ham developer")
        #expect(EquipmentCatalog.detail("suspension_trainer") == "TRX-style straps")
        #expect(EquipmentCatalog.detail("landmine") == nil)
        #expect(EquipmentCatalog.detail("barbell") == nil)
    }

    @MainActor @Test func defaultGymIncludesNewItemsButNotOther() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: UUIDv7.make())
        try store.addDefaultProfilesIfNone()
        let gym = try #require(try store.profiles().first { $0.name == "Gym" })
        #expect(gym.equipment.contains("squat_rack") && gym.equipment.contains("suspension_trainer"))
        #expect(!gym.equipment.contains("other"))
        #expect(Set(gym.equipment) == Set(EquipmentCatalog.all.filter { $0 != "other" }))
    }

    @Test func parallettesHasATitle() {
        #expect(EquipmentCatalog.title("parallettes") == "Parallettes")
    }
}
