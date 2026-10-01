import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SettingsStoreTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func updateTouchesSettings() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.units = UnitSystem.imperial.rawValue; $0.defaultRestS = 90 }
        let s = try store.settings()
        #expect(s.unitSystem == .imperial)
        #expect(s.defaultRestS == 90)
        #expect(s.needsSync)
        #expect(s.updatedAt == t0)
    }

    @Test func proteinTargetIsClampedToTheSpecRangeAndRounded() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.setProteinGPerKg(1.7000000000000002)
        #expect(try store.settings().proteinGPerKg == 1.7)
        try store.setProteinGPerKg(3)
        #expect(try store.settings().proteinGPerKg == 2.2)
        try store.setProteinGPerKg(0.5)
        #expect(try store.settings().proteinGPerKg == 1.2)
        #expect(try store.settings().needsSync)
    }

    @Test func platesAndBandsAreCleaned() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId)
        try store.setPlates([PlateSpec(kg: 5, count: 2), PlateSpec(kg: 0, count: 2), PlateSpec(kg: 20, count: 0), PlateSpec(kg: 25, count: 2)])
        #expect(try store.settings().plates == [PlateSpec(kg: 25, count: 2), PlateSpec(kg: 5, count: 2)])
        try store.setBands([BandSpec(color: " green ", kg: 30), BandSpec(color: "", kg: 5), BandSpec(color: "red", kg: 10)])
        #expect(try store.settings().bands == [BandSpec(color: "red", kg: 10), BandSpec(color: "green", kg: 30)])
    }

    @Test func profileCRUDAndExclusiveWeekdays() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId)
        try store.addDefaultProfilesIfNone()
        try store.addDefaultProfilesIfNone()                   // idempotent
        let profiles = try store.profiles()
        #expect(profiles.map(\.name) == ["Gym", "Home", "Nothing"])
        let gym = profiles[0], home = profiles[1]
        #expect(gym.defaultWeekdays == [1, 2, 3, 4, 5])
        #expect(profiles[2].equipment == [])                   // "Nothing" = bodyweight only

        try store.updateProfile(home, name: "Home", equipment: home.equipment, weekdays: [5, 6, 7])
        #expect(home.defaultWeekdays == [5, 6, 7])
        #expect(gym.defaultWeekdays == [1, 2, 3, 4])            // Friday moved to Home
        #expect(gym.needsSync)

        try store.deleteProfile(home)
        #expect(try store.profiles().map(\.name) == ["Gym", "Nothing"])
        #expect(home.isDeleted)
    }
}
