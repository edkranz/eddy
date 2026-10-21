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
        #expect(s.unitSystem == .metric)
        _ = try UserSettings.current(userId: userId, in: context)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).count == 1)
    }

    /// The server's first-sign-in row (backend/migrations/0001_core.sql column defaults plus
    /// DEFAULT_PLATES / DEFAULT_BANDS in backend/src/auth/users.ts) is the source of truth.
    @Test func defaultsMatchTheServersFirstSignInRow() throws {
        let context = try makeContext()
        let row = try UserSettings.current(userId: userId, in: context).toRow()
        let server: Row = [
            "units": .string("metric"), "timezone": .string("Australia/Sydney"), "sex": .null, "birth_year": .null,
            "training_status": .string("trained"), "preferred_training_time": .string("07:00"),
            "hr_rest": .null, "hr_max": .null, "protein_g_per_kg": .number(1.6), "bar_kg": .number(20),
            "plates": .array([
                .object(["kg": .number(25), "count": .number(2)]), .object(["kg": .number(20), "count": .number(1)]),
                .object(["kg": .number(15), "count": .number(1)]), .object(["kg": .number(10), "count": .number(1)]),
                .object(["kg": .number(5), "count": .number(1)]), .object(["kg": .number(2.5), "count": .number(1)]),
                .object(["kg": .number(1.25), "count": .number(1)]),
            ]),
            "bands": .array([
                .object(["color": .string("orange"), "kg": .number(4)]), .object(["color": .string("red"), "kg": .number(8)]),
                .object(["color": .string("blue"), "kg": .number(14)]), .object(["color": .string("green"), "kg": .number(18)]),
                .object(["color": .string("black"), "kg": .number(29)]), .object(["color": .string("purple"), "kg": .number(43)]),
            ]),
            "default_rest_s": .number(120), "preferences": .object([:]), "dumbbell_increment_kg": .number(2),
            "today_profile": .null,
        ]
        for (key, value) in server { #expect(row[key] == value, "\(key)") }

        // A server row missing the JSON columns falls back to the same defaults.
        var sparse = row
        sparse["plates"] = nil; sparse["bands"] = nil
        sparse["updated_at"] = .string("2026-01-01T00:00:00.000Z")
        try UserSettings.apply(row: sparse, in: context)
        let applied = try UserSettings.current(userId: userId, in: context).toRow()
        #expect(applied["plates"] == server["plates"])
        #expect(applied["bands"] == server["bands"])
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
                                     "protein_g_per_kg", "bar_kg", "plates", "bands", "default_rest_s", "preferences",
                                     "dumbbell_increment_kg", "today_profile", "notifications", "cable_increment_kg",
                                     "machine_increment_kg"]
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

    /// Dumbbell weights are logged as totals; the per-dumbbell step (migration 0012) syncs both ways.
    @Test func dumbbellIncrementRoundTrips() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        #expect(s.dumbbellIncrementKg == 2)
        var row = s.toRow()
        row["dumbbell_increment_kg"] = .number(2.5)
        row["updated_at"] = .string("2026-01-01T00:00:00.000Z")
        try UserSettings.apply(row: row, in: context)
        #expect(s.dumbbellIncrementKg == 2.5)
        #expect(s.toRow()["dumbbell_increment_kg"] == .number(2.5))
        row["dumbbell_increment_kg"] = nil
        row["updated_at"] = .string("2026-01-02T00:00:00.000Z")
        try UserSettings.apply(row: row, in: context)
        #expect(s.dumbbellIncrementKg == 2)
    }

    /// v1.1: today_profile is JSON { date, profile_id } or null; anything malformed reads as unset.
    @Test func todayProfileRoundTripsAndToleratesBadValues() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        var row = s.toRow()
        let pick: JSONValue = .object(["date": .string("2026-10-05"), "profile_id": .string("0192a000-0000-7000-8000-0000000000bb")])
        row["today_profile"] = pick
        row["updated_at"] = .string("2026-01-01T00:00:00.000Z")
        try UserSettings.apply(row: row, in: context)
        #expect(s.todayProfileDate == "2026-10-05")
        #expect(s.todayProfileId == "0192a000-0000-7000-8000-0000000000bb")
        #expect(s.toRow()["today_profile"] == pick)
        #expect(s.pickedProfileId(on: "2026-10-05") == UUID(uuidString: "0192a000-0000-7000-8000-0000000000bb"))
        #expect(s.pickedProfileId(on: "2026-10-06") == nil)

        row["today_profile"] = .object(["date": .number(3)])
        row["updated_at"] = .string("2026-01-02T00:00:00.000Z")
        try UserSettings.apply(row: row, in: context)
        #expect(s.todayProfileDate == nil && s.todayProfileId == nil)
        #expect(s.toRow()["today_profile"] == .null)
    }
}
