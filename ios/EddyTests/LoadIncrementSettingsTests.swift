import Foundation
import Testing
@testable import Eddy

/// Settings › Workout › Cable step and Machine step: nil is the engine's default, anything else is the stack step in kg.
@MainActor
struct LoadIncrementSettingsTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000e")!

    @Test func stepsStoreHalfKilosAndGoBackToDefault() throws {
        let store = SettingsStore(context: try makeContext(), userId: userId, clock: { t0 })
        #expect(try store.settings().cableIncrementKg == nil)
        try store.setCableIncrementKg(3)
        try store.setMachineIncrementKg(1.5)
        var row = try store.settings().toRow()
        #expect(row["cable_increment_kg"] == .number(3))
        #expect(row["machine_increment_kg"] == .number(1.5))
        #expect(try store.settings().needsSync)
        try store.setCableIncrementKg(UserSettings.defaultStackIncrementKg)   // back onto 2.5: the default again
        row = try store.settings().toRow()
        #expect(row["cable_increment_kg"] == .null)
        #expect(row["machine_increment_kg"] == .number(1.5))
    }

    @Test func stepsClampToTheRange() {
        #expect(SettingsStore.storedStackIncrement(0) == 0.5)
        #expect(SettingsStore.storedStackIncrement(40) == 20)
        #expect(SettingsStore.storedStackIncrement(3.2) == 3)
    }
}
