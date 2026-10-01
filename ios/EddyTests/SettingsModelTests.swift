import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SettingsModelTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func currentCreatesCleanEpochDefaultsOnce() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        #expect(s.needsSync == false)
        #expect(s.updatedAt == Date(timeIntervalSince1970: 0))
        #expect(s.barKg == 20)
        #expect(s.defaultRestS == 120)
        #expect(s.plates.first == PlateSpec(kg: 25, count: 4))
        #expect(s.unitSystem == .metric)
        _ = try UserSettings.current(userId: userId, in: context)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).count == 1)
    }

    @Test func serverRowReplacesEpochDefaults() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        let row: Row = [
            "id": .string(userId.wireString), "units": .string("imperial"), "timezone": .string("Europe/London"),
            "training_status": .string("untrained"), "preferred_training_time": .string("18:00"),
            "protein_g_per_kg": .number(2), "bar_kg": .number(15),
            "plates": .array([.object(["kg": .number(10), "count": .number(4)])]),
            "bands": .array([.object(["color": .string("red"), "kg": .number(12)])]),
            "default_rest_s": .number(90), "preferences": .object(["days_per_week": .number(4)]),
            "created_at": .string(iso(t0)), "updated_at": .string(iso(t0)), "deleted_at": .null, "server_seq": .number(7),
        ]
        try UserSettings.apply(row: row, in: context)
        #expect(s.unitSystem == .imperial)
        #expect(s.barKg == 15)
        #expect(s.plates == [PlateSpec(kg: 10, count: 4)])
        #expect(s.bands == [BandSpec(color: "red", kg: 12)])
        #expect(s.defaultRestS == 90)
        #expect(s.toRow()["preferences"] == .object(["days_per_week": .number(4)]))
        #expect(s.serverSeq == 7)
    }

    @Test func settingsRowHasEveryColumn() throws {
        let context = try makeContext()
        let s = UserSettings(id: userId)
        context.insert(s)
        let keys = Set(s.toRow().keys)
        let expected: Set<String> = ["id", "created_at", "updated_at", "deleted_at", "units", "timezone", "sex",
                                     "birth_year", "training_status", "preferred_training_time", "hr_rest", "hr_max",
                                     "protein_g_per_kg", "bar_kg", "plates", "bands", "default_rest_s", "preferences"]
        #expect(keys == expected)
    }

    @Test func equipmentProfileRoundTrip() throws {
        let context = try makeContext()
        let p = EquipmentProfile(name: "Home", equipment: ["dumbbell", "pull_up_bar"], defaultWeekdays: [6, 7],
                                 createdAt: t0, updatedAt: t0)
        context.insert(p)
        let row = p.toRow()
        #expect(row["equipment"] == .array([.string("dumbbell"), .string("pull_up_bar")]))
        #expect(row["default_weekdays"] == .array([.number(6), .number(7)]))
        #expect(p.allows(["dumbbell"]))
        #expect(p.allows([]))                                   // bodyweight always fits
        #expect(!p.allows(["barbell"]))
        #expect(!p.allows(["dumbbell", "bench"]))

        let other = try makeContext()
        try EquipmentProfile.apply(row: row, in: other)
        let copy = try #require(try EquipmentProfile.find(id: p.id, in: other))
        #expect(copy.defaultWeekdays == [6, 7])
        #expect(copy.equipment == ["dumbbell", "pull_up_bar"])
    }
}
