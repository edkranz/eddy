import Foundation
import SwiftData
import Testing
@testable import Eddy

/// One row of every synced model. `coversEverySyncedType` fails when a milestone adds a type without a factory here.
@MainActor
enum SyncFixtures {
    static func oneOfEach(userId: UUID = UUIDv7.make()) -> [any SyncRecord] {
        let workout = Workout(name: "Push", startedAt: t0, endedAt: t0)
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: "pushups", sort: 0)
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        let food = CustomFood(name: "Shake", proteinPer100g: 10, servings: [FoodServing(label: "scoop", grams: 30)])
        let doc = (try? JSONEncoder().encode(TemplateDoc.empty)) ?? Data()
        return [
            UserSettings(id: userId),
            EquipmentProfile(name: "Gym", equipment: ["barbell"], defaultWeekdays: [1, 3]),
            Exercise(id: UUIDv7.string(), userId: userId.wireString, name: "Mine"),
            RoutineFolder(name: "F"),
            Routine(name: "R"),
            workout,
            wex,
            WorkoutSet(workoutExerciseId: wex.id, sort: 0, reps: 5),
            BodyMeasurement(kind: "weight", value: 80, unit: "kg", at: t0),
            ProgressPhoto(r2Key: "", pose: "front", at: t0),
            MuscleOverride(muscleId: "chest", tauH: 30),
            ExerciseSettings(exerciseId: "pullups", repsMin: 5, repsMax: 8, ignoreNextTarget: true,
                             suppressWarnings: ["rir_drift"], preference: .prefer, maxTestIntervalDays: 28,
                             reason: "Follows the GTG policy"),
            PlannedWorkout(date: "2026-10-02", name: "Plan", docData: doc),
            SkillGoal(skillId: "planche", currentStepId: "planche-tuck", startedAt: t0,
                      stepHistory: [SkillStepHistoryEntry(stepId: "planche-tuck", at: t0)]),
            SkillMeasurement(skillId: "front-splits-left", stepId: nil, metric: "gap", value: 10, unit: "cm", at: t0),
            ImportedActivity(hkUuid: UUID().uuidString, type: "run", startedAt: t0, endedAt: t0.addingTimeInterval(1800)),
            program,
            GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done, at: t0),
            food,
            FoodLog(at: t0, foodId: food.id.wireString, grams: 30, proteinG: 3),
            SavedMeal(name: "Brekky", items: [SavedMealItem(foodId: nil, name: "Eggs", grams: 100, proteinG: 12.6, kcal: nil)]),
        ]
    }
}

/// The backend's SYNC_TABLES, exported by `pnpm -C backend sync-tables:export` (a backend test keeps it current).
struct SyncTableContract: Decodable {
    let columns: [String]
    let json: [String]
    let bool: [String]

    static func load() throws -> [String: SyncTableContract] {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "sync-tables", withExtension: "json"))
        return try JSONDecoder().decode([String: SyncTableContract].self, from: Data(contentsOf: url))
    }
}

private final class BundleToken {}

@MainActor
struct SyncContractTests {
    @Test func coversEverySyncedType() {
        let fixtureTables = Set(SyncFixtures.oneOfEach().map { type(of: $0).tableName })
        let registryTables = Set(SyncRegistry.types.map { $0.tableName })
        #expect(fixtureTables == registryTables)
    }

    @Test func registryHasExactlyTheBackendTables() throws {
        let contract = try SyncTableContract.load()
        let tables = SyncRegistry.types.map { $0.tableName }
        #expect(Set(tables) == Set(contract.keys))
        #expect(tables.count == Set(tables).count)
    }

    /// Every pushed row carries exactly the backend's columns (no column the server drops silently, none it never
    /// receives — a nil value is sent as null so it can clear the server's copy), with JSON columns as real JSON and
    /// boolean columns as true/false.
    @Test func everyToRowMatchesTheBackendColumns() throws {
        let contract = try SyncTableContract.load()
        let standard: Set<String> = ["created_at", "updated_at", "deleted_at"]
        for record in SyncFixtures.oneOfEach() {
            let table = type(of: record).tableName
            let def = try #require(contract[table], "no backend table \(table)")
            let row = record.toRow()
            #expect(Set(row.keys) == Set(def.columns).union(standard), "\(table) keys")
            for (column, value) in row where !standard.contains(column) {
                switch value {
                case .array, .object:
                    #expect(def.json.contains(column), "\(table).\(column) is JSON but not a JSON column")
                case .bool:
                    #expect(def.bool.contains(column), "\(table).\(column) is a bool but not a bool column")
                case .null:
                    break
                case .number, .string:
                    #expect(!def.json.contains(column) && !def.bool.contains(column), "\(table).\(column) is a scalar")
                }
            }
        }
    }

    /// A pulled row (the pushed row as the server returns it) applies back onto an equal row.
    @Test func everyRowRoundTripsThroughApply() throws {
        let context = try makeContext()
        for record in SyncFixtures.oneOfEach() {
            try roundTrip(record, in: context)
        }
    }

    private func roundTrip<T: SyncRecord>(_ record: T, in context: ModelContext) throws {
        var row = record.toRow()
        row["server_seq"] = .number(7)
        try T.apply(row: row, in: context)
        let id = record.syncId
        var applied: T?
        for candidate in try context.fetch(FetchDescriptor<T>()) where candidate.syncId == id { applied = candidate }
        let found = try #require(applied, "\(T.tableName) row not applied")
        let expected = record.toRow()
        let actual = found.toRow()
        #expect(actual == expected, "\(T.tableName) round trip")
        #expect(found.needsSync == false)
    }
}
