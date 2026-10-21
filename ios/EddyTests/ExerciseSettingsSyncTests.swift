import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Contract 6 (backlog batch): `user_exercise_settings`, equipment alternatives, trend flags, plan notes, `doc_rev`,
/// load steps and the template set's `max_test` and `hold_s_max`.
@MainActor
struct ExerciseSettingsSyncTests {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func fetchAll(_ context: ModelContext) throws -> [ExerciseSettings] {
        try context.fetch(FetchDescriptor<ExerciseSettings>())
    }

    // MARK: user_exercise_settings

    @Test func exerciseSettingsRoundTripsThroughSync() throws {
        let context = try makeContext()
        let s = ExerciseSettings(exerciseId: "pullups", repsMin: 5, repsMax: 8, loadIncrementKg: 1.25,
                                 ignoreNextTarget: true, suppressWarnings: ["e1rm_stall", "rir_drift"],
                                 preference: .prefer, maxTestIntervalDays: 28, reason: "Follows the GTG policy", now: t0)
        var row = s.toRow()
        #expect(row["exercise_id"] == .string("pullups"))
        #expect(row["ignore_next_target"] == .bool(true))
        #expect(row["suppress_warnings"] == .array([.string("e1rm_stall"), .string("rir_drift")]))
        #expect(row["preference"] == .string("prefer"))
        #expect(row["reason"] == .string("Follows the GTG policy"))
        row["server_seq"] = .number(9)
        try ExerciseSettings.apply(row: row, in: context)
        let applied = try #require(try fetchAll(context).first)
        #expect(applied.id == s.id)
        #expect(applied.exerciseId == "pullups")
        #expect(applied.repsMin == 5 && applied.repsMax == 8)
        #expect(applied.loadIncrementKg == 1.25)
        #expect(applied.ignoreNextTarget)
        #expect(applied.suppressWarnings == ["e1rm_stall", "rir_drift"])
        #expect(applied.preference == .prefer)
        #expect(applied.maxTestIntervalDays == 28)
        #expect(applied.reason == "Follows the GTG policy")
        #expect(applied.serverSeq == 9 && !applied.needsSync)
        #expect(applied.toRow() == row.filter { $0.key != "server_seq" })
    }

    @Test func emptySettingsPushNullsAndTolerateStringJSON() throws {
        let context = try makeContext()
        let s = ExerciseSettings(exerciseId: "squat", now: t0)
        let row = s.toRow()
        for key in ["reps_min", "reps_max", "load_increment_kg", "preference", "max_test_interval_days", "reason"] {
            #expect(row[key] == .null, "\(key)")
        }
        #expect(row["ignore_next_target"] == .bool(false))
        #expect(row["suppress_warnings"] == .array([]))
        // D1 hands JSON columns back as strings and flags as 0/1.
        var wire = row
        wire["suppress_warnings"] = .string(#"["equipment_missing"]"#)
        wire["ignore_next_target"] = .number(1)
        wire["reason"] = .string("No rack at this gym")
        try ExerciseSettings.apply(row: wire, in: context)
        let applied = try #require(try fetchAll(context).first)
        #expect(applied.suppressWarnings == ["equipment_missing"])
        #expect(applied.ignoreNextTarget)
    }

    @Test func anUnknownPreferenceReadsAsNone() throws {
        let context = try makeContext()
        var row = ExerciseSettings(exerciseId: "squat", now: t0).toRow()
        row["preference"] = .string("mandatory")
        try ExerciseSettings.apply(row: row, in: context)
        #expect(try fetchAll(context).first?.preference == nil)
    }

    /// The server rejects `ignore_next_target` or `suppress_warnings` without a reason in the same row.
    @Test func aSwitchNeedsAReasonInTheSameRow() {
        let bare = ExerciseSettings(exerciseId: "squat", now: t0)
        #expect(bare.hasRequiredReason)
        bare.ignoreNextTarget = true
        #expect(!bare.hasRequiredReason)
        bare.reason = "   "
        #expect(!bare.hasRequiredReason)
        bare.reason = "Coach is deloading it"
        #expect(bare.hasRequiredReason)
        let suppressing = ExerciseSettings(exerciseId: "bench", suppressWarnings: ["rir_drift"], now: t0)
        #expect(!suppressing.hasRequiredReason)
        suppressing.reason = "RIR is noisy here"
        #expect(suppressing.hasRequiredReason)
        // A reason alone, with no switch, is fine.
        #expect(ExerciseSettings(exerciseId: "row", reason: "note", now: t0).hasRequiredReason)
    }

    @Test func aPulledRowForTheSameExerciseUnderAnotherIdReplacesTheLocalOne() throws {
        let context = try makeContext()
        let local = ExerciseSettings(exerciseId: "pullups", preference: .avoid, now: t0)
        context.insert(local)
        let server = ExerciseSettings(exerciseId: "pullups", preference: .prefer, now: t0)
        var row = server.toRow()
        row["server_seq"] = .number(3)
        try ExerciseSettings.apply(row: row, in: context)
        try context.save()
        let live = try fetchAll(context).filter { $0.deletedAt == nil }
        #expect(live.count == 1)
        #expect(live.first?.id == server.id)
        #expect(live.first?.preference == .prefer)
        #expect(local.deletedAt != nil && !local.needsSync)
    }

    /// An unpushed local row's own settings are not lost when the server's row for the exercise wins: the fields the
    /// server row leaves empty, and the ones the athlete changed after it, move onto it and push.
    @Test func aWinningServerRowTakesTheUnpushedLocalRowsSettings() throws {
        let context = try makeContext()
        let local = ExerciseSettings(exerciseId: "pullups", repsMin: 6, repsMax: 10, loadIncrementKg: 1.25,
                                     maxTestIntervalDays: 14, now: t0.addingTimeInterval(-60))
        context.insert(local)
        let server = ExerciseSettings(exerciseId: "pullups", repsMin: 8, preference: .prefer, reason: nil, now: t0)
        var row = server.toRow()
        row["server_seq"] = .number(3)
        try ExerciseSettings.apply(row: row, in: context)
        try context.save()
        let winner = try #require(try fetchAll(context).first { $0.deletedAt == nil })
        #expect(winner.id == server.id)
        // The server's rep range was set after the local edit: it stays, as a pair.
        #expect(winner.repsMin == 8 && winner.repsMax == nil)
        #expect(winner.preference == .prefer)
        #expect(winner.loadIncrementKg == 1.25 && winner.maxTestIntervalDays == 14)
        #expect(winner.needsSync)
        #expect(local.deletedAt != nil && !local.needsSync)

        // A local edit newer than the server row wins its fields.
        let context2 = try makeContext()
        let newer = ExerciseSettings(exerciseId: "dips", repsMin: 5, repsMax: 8, preference: .avoid, now: t0.addingTimeInterval(60))
        context2.insert(newer)
        var row2 = ExerciseSettings(exerciseId: "dips", repsMin: 10, repsMax: 15, preference: .prefer, now: t0).toRow()
        row2["server_seq"] = .number(4)
        try ExerciseSettings.apply(row: row2, in: context2)
        try context2.save()
        let winner2 = try #require(try context2.fetch(FetchDescriptor<ExerciseSettings>()).first { $0.deletedAt == nil })
        #expect(winner2.repsMin == 5 && winner2.repsMax == 8 && winner2.preference == .avoid && winner2.needsSync)
    }

    @Test func aTombstoneRoundTrips() throws {
        let context = try makeContext()
        let s = ExerciseSettings(exerciseId: "squat", preference: .avoid, now: t0)
        context.insert(s)
        s.markDeleted(at: t0.addingTimeInterval(60))
        var row = s.toRow()
        row["server_seq"] = .number(4)
        try ExerciseSettings.apply(row: row, in: context)
        #expect(s.deletedAt != nil && !s.needsSync)
    }

    @Test func forExerciseFindsTheLiveRow() throws {
        let context = try makeContext()
        let dead = ExerciseSettings(exerciseId: "squat", now: t0)
        dead.deletedAt = t0
        let live = ExerciseSettings(exerciseId: "squat", preference: .avoid, now: t0)
        context.insert(dead); context.insert(live)
        #expect(try ExerciseSettings.forExercise("squat", in: context)?.id == live.id)
        #expect(try ExerciseSettings.forExercise("bench", in: context) == nil)
    }

    @Test func settingsAreWipedOnSignOut() throws {
        let context = try makeContext()
        context.insert(ExerciseSettings(exerciseId: "squat", now: t0))
        try context.save()
        try LocalStore.wipeUserData(context)
        #expect(try fetchAll(context).isEmpty)
    }

    // MARK: Equipment alternatives and doability

    @Test func equipmentAlternativesDecodeAndDefaultToEmpty() throws {
        let row: Row = [
            "id": .string("ex1"), "name": .string("Chin-up"), "equipment": .array([.string("pull_up_bar")]),
            "equipment_alternatives": .array([.array([.string("rings")]), .array([])]),
        ]
        let ex = Exercise(id: "ex1", name: "x")
        ex.update(from: row)
        #expect(ex.equipmentAlternatives == [["rings"], []])
        #expect(ex.toRow()["equipment_alternatives"] == .array([.array([.string("rings")]), .array([])]))
        let older: Row = ["id": .string("ex2"), "name": .string("Old")]
        ex.update(from: older)
        #expect(ex.equipmentAlternatives.isEmpty)
        // As a JSON string (D1 TEXT).
        ex.update(from: ["id": .string("ex1"), "equipment_alternatives": .string(#"[["dumbbell","bench"]]"#)])
        #expect(ex.equipmentAlternatives == [["dumbbell", "bench"]])
    }

    @Test func doableThroughAnAlternativeSet() {
        let ex = Exercise(id: "row", name: "Row", equipment: ["barbell"])
        ex.equipmentAlternatives = [["dumbbell"], ["cable", "bench"]]
        #expect(ex.isDoable(with: ["barbell"]))
        #expect(ex.isDoable(with: ["dumbbell"]))
        #expect(ex.isDoable(with: ["cable", "bench", "machine"]))
        #expect(!ex.isDoable(with: ["cable"]))
        #expect(!ex.isDoable(with: []))
        // Bodyweight is always doable, and an empty alternative means bodyweight.
        #expect(Exercise(id: "pushup", name: "Push-up").isDoable(with: []))
        let withBodyweightAlternative = Exercise(id: "dip", name: "Dip", equipment: ["dip_bars"])
        withBodyweightAlternative.equipmentAlternatives = [[]]
        #expect(withBodyweightAlternative.isDoable(with: []))
        // `other` is an ordinary item.
        let odd = Exercise(id: "odd", name: "Odd", equipment: ["other"])
        #expect(!odd.isDoable(with: ["barbell"]))
        #expect(odd.isDoable(with: ["other"]))
    }

    @Test func doableNormalisesLikeTheBackend() {
        // Whitespace and case do not matter, and the bodyweight spellings are free inside any set.
        let body = Exercise(id: "pu", name: "Push-up", equipment: ["body only"])
        #expect(body.isDoable(with: []))
        for spelling in ["", "Body Only", " bodyweight ", "body weight", "None"] {
            #expect(Exercise(id: "x", name: "X", equipment: [spelling]).isDoable(with: []), "\(spelling)")
        }
        let mixed = Exercise(id: "m", name: "M", equipment: ["Dumbbell", "body only"])
        #expect(mixed.isDoable(with: ["dumbbell"]))
        #expect(!mixed.isDoable(with: ["barbell"]))
        let viaAlternative = Exercise(id: "a", name: "A", equipment: ["barbell"])
        viaAlternative.equipmentAlternatives = [["body only"]]
        #expect(viaAlternative.isDoable(with: []))
        #expect(Exercise(id: "c", name: "C", equipment: [" Cable "]).isDoable(with: ["cable"]))
    }

    // MARK: Trend flag, plan notes

    @Test func workoutExerciseCarriesTheTrendFlagAndPlanNotes() throws {
        let context = try makeContext()
        let wex = WorkoutExercise(workoutId: UUIDv7.make(), exerciseId: "squat", sort: 0)
        #expect(!wex.excludeFromTrends && wex.planNotes == nil)
        wex.excludeFromTrends = true
        wex.planNotes = "Pause at the bottom"
        var row = wex.toRow()
        #expect(row["exclude_from_trends"] == .bool(true))
        #expect(row["plan_notes"] == .string("Pause at the bottom"))
        row["server_seq"] = .number(2)
        // A synced local copy: an unsynced one made a moment after `wex` would win last-writer-wins and skip the row.
        let other = WorkoutExercise(id: wex.id, workoutId: wex.workoutId, exerciseId: "squat", sort: 0, needsSync: false)
        context.insert(other)
        try WorkoutExercise.apply(row: row, in: context)
        #expect(other.excludeFromTrends)
        #expect(other.planNotes == "Pause at the bottom")
        // A row from a server without the columns leaves them alone; null clears the notes.
        var older = row
        older.removeValue(forKey: "exclude_from_trends")
        older.removeValue(forKey: "plan_notes")
        try WorkoutExercise.apply(row: older, in: context)
        #expect(other.excludeFromTrends && other.planNotes == "Pause at the bottom")
        var cleared = row
        cleared["exclude_from_trends"] = .number(0)
        cleared["plan_notes"] = .null
        try WorkoutExercise.apply(row: cleared, in: context)
        #expect(!other.excludeFromTrends && other.planNotes == nil)
    }

    // MARK: doc_rev

    private static let docJSON = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"squat","sets":[{"type":"normal","reps_max":5}]}]}]}"#

    @Test func docRevSyncsAndDefaultsToZero() throws {
        let context = try makeContext()
        let plan = PlannedWorkout(date: "2026-10-22", name: "Legs", docData: Data(Self.docJSON.utf8))
        #expect(plan.docRev == 0)
        #expect(plan.toRow()["doc_rev"] == .number(0))
        var row = plan.toRow()
        row["doc_rev"] = .number(3)
        row["server_seq"] = .number(5)
        try PlannedWorkout.apply(row: row, in: context)
        let applied = try #require(try context.fetch(FetchDescriptor<PlannedWorkout>()).first { $0.id == plan.id })
        #expect(applied.docRev == 3)
        // A server without the column leaves it alone.
        row.removeValue(forKey: "doc_rev")
        try PlannedWorkout.apply(row: row, in: context)
        #expect(applied.docRev == 3)
    }

    @Test func localDocEditBumpsDocRev() throws {
        let plan = PlannedWorkout(date: "2026-10-22", name: "Legs", docData: Data(Self.docJSON.utf8))
        plan.docRev = 2
        let edited = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(type: .normal, repsMin: 6, repsMax: 8)]),
        ])])
        plan.editDoc(edited, at: t0)
        #expect(plan.docRev == 3)
        #expect(plan.needsSync)
        #expect(plan.updatedAt == t0)
        #expect(plan.templateDoc?.allItems.map(\.exerciseId) == ["bench"])
        plan.editDoc(.empty)
        #expect(plan.docRev == 4)
        #expect(plan.toRow()["doc_rev"] == .number(4))
    }

    // MARK: Load steps

    @Test func cableAndMachineIncrementsSyncAndMayBeNull() throws {
        let context = try makeContext()
        let id = UUIDv7.make()
        let settings = UserSettings(id: id)
        #expect(settings.cableIncrementKg == nil && settings.machineIncrementKg == nil)
        #expect(settings.toRow()["cable_increment_kg"] == .null)
        settings.cableIncrementKg = 2.5
        settings.machineIncrementKg = 5
        var row = settings.toRow()
        #expect(row["cable_increment_kg"] == .number(2.5) && row["machine_increment_kg"] == .number(5))
        row["server_seq"] = .number(1)
        context.insert(UserSettings(id: id))
        try UserSettings.apply(row: row, in: context)
        let applied = try #require(try UserSettings.find(id: id, in: context))
        #expect(applied.cableIncrementKg == 2.5 && applied.machineIncrementKg == 5)
        row["cable_increment_kg"] = .null
        try UserSettings.apply(row: row, in: context)
        #expect(applied.cableIncrementKg == nil && applied.machineIncrementKg == 5)
    }

    // MARK: Template set

    @Test func templateSetDecodesMaxTestAndHoldSMax() throws {
        let wire = #"{"type":"normal","hold_s":30,"hold_s_max":45,"weight_kg":16,"max_test":true}"#
        let set = try JSONDecoder().decode(TemplateSet.self, from: Data(wire.utf8))
        #expect(set.holdS == 30 && set.holdSMax == 45.0 && set.maxTest == true)
        let text = String(data: try JSONEncoder().encode(set), encoding: .utf8) ?? ""
        #expect(text.contains(#""hold_s_max":45"#) && text.contains(#""max_test":true"#))
        // Both are optional and omitted when nil (zod .optional() rejects null).
        let plain = try JSONDecoder().decode(TemplateSet.self, from: Data(#"{"type":"normal","reps_max":5}"#.utf8))
        #expect(plain.maxTest == nil && plain.holdSMax == nil)
        let plainText = String(data: try JSONEncoder().encode(plain), encoding: .utf8) ?? ""
        #expect(!plainText.contains("max_test") && !plainText.contains("hold_s_max"))
    }

    // MARK: Sync contract

    @Test func theSyncContractIsVersionSix() {
        #expect(SyncEngine.contractVersion == 6)
    }
}
