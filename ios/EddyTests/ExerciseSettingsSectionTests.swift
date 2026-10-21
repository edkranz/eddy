import Foundation
import SwiftData
import Testing
@testable import Eddy

/// The exercise page's "Your settings" section: the store behind it (`ExerciseSettingsStore`) and the read-only text
/// for the coach's switches. One live row per exercise; saving all-default deletes the row (a tombstone for sync).
@MainActor
struct ExerciseSettingsStoreTests {
    private func makeStore(_ context: ModelContext) -> ExerciseSettingsStore {
        ExerciseSettingsStore(context: context, clock: { t0 })
    }

    private func liveRows(_ context: ModelContext) throws -> [ExerciseSettings] {
        try context.fetch(FetchDescriptor<ExerciseSettings>()).filter { $0.deletedAt == nil }
    }

    @Test func savingCreatesOneRowAndLaterSavesEditIt() throws {
        let context = try makeContext()
        let store = makeStore(context)
        var draft = ExerciseSettingsDraft(exerciseId: "squat")
        draft.repsMin = 5
        draft.repsMax = 8
        draft.loadIncrementKg = 5
        draft.preference = .prefer
        draft.maxTestIntervalDays = 28
        let row = try #require(try store.save(draft))
        #expect(row.exerciseId == "squat" && row.repsMin == 5 && row.repsMax == 8 && row.loadIncrementKg == 5)
        #expect(row.preference == .prefer && row.maxTestIntervalDays == 28)
        #expect(row.needsSync && row.updatedAt == t0 && row.hasRequiredReason)

        draft.preference = .avoid
        let again = try #require(try store.save(draft))
        #expect(again.id == row.id && again.preference == .avoid)
        #expect(try liveRows(context).count == 1)
    }

    @Test func savingDefaultsDeletesTheRow() throws {
        let context = try makeContext()
        let store = makeStore(context)
        var draft = ExerciseSettingsDraft(exerciseId: "squat")
        draft.preference = .avoid
        let row = try #require(try store.save(draft))
        row.needsSync = false

        let cleared = ExerciseSettingsDraft(exerciseId: "squat")
        #expect(cleared.isAllDefault)
        #expect(try store.save(cleared) == nil)
        // Soft delete: the tombstone is what sync pushes.
        #expect(row.deletedAt != nil && row.needsSync)
        #expect(try liveRows(context).isEmpty)
        #expect(try ExerciseSettings.forExercise("squat", in: context) == nil)

        // A new edit after the delete is a new live row (the unique index is among live rows).
        let fresh = try #require(try store.save(draft))
        #expect(fresh.id != row.id && fresh.deletedAt == nil)
        #expect(try liveRows(context).count == 1)
    }

    @Test func savingDefaultsWithNoRowWritesNothing() throws {
        let context = try makeContext()
        #expect(try makeStore(context).save(ExerciseSettingsDraft(exerciseId: "squat")) == nil)
        #expect(try context.fetch(FetchDescriptor<ExerciseSettings>()).isEmpty)
    }

    @Test func aRowThatStillHoldsACoachSwitchIsKeptWhenTheFieldsAreDefault() throws {
        let context = try makeContext()
        let coach = ExerciseSettings(exerciseId: "pullup", ignoreNextTarget: true, reason: "GTG policy")
        context.insert(coach)
        let store = makeStore(context)
        var draft = ExerciseSettingsDraft(exerciseId: "pullup", row: coach)
        draft.preference = .prefer
        _ = try store.save(draft)
        draft.preference = nil
        let kept = try #require(try store.save(draft))
        #expect(kept.id == coach.id && kept.deletedAt == nil)
        #expect(kept.ignoreNextTarget && kept.reason == "GTG policy")
    }

    @Test func savingNeverTouchesTheCoachSwitchesOrTheReason() throws {
        let context = try makeContext()
        let coach = ExerciseSettings(exerciseId: "squat", ignoreNextTarget: true,
                                     suppressWarnings: ["rir_drift"], reason: "Deload week")
        context.insert(coach)
        var draft = ExerciseSettingsDraft(exerciseId: "squat", row: coach)
        draft.maxTestIntervalDays = 14
        let saved = try #require(try makeStore(context).save(draft))
        #expect(saved.ignoreNextTarget && saved.suppressWarnings == ["rir_drift"] && saved.reason == "Deload week")
        #expect(saved.maxTestIntervalDays == 14)
    }

    @Test func savingRefusesARowThatWouldFailTheServersReasonRule() throws {
        let context = try makeContext()
        let broken = ExerciseSettings(exerciseId: "squat", suppressWarnings: ["e1rm_stall"], reason: "  ")
        context.insert(broken)
        broken.needsSync = false
        var draft = ExerciseSettingsDraft(exerciseId: "squat", row: broken)
        draft.preference = .avoid
        #expect(throws: ExerciseSettingsError.missingReason) { try makeStore(context).save(draft) }
        #expect(broken.preference == nil && !broken.needsSync)
    }

    @Test func fieldsAreClampedToWhatTheServerAccepts() throws {
        let context = try makeContext()
        var draft = ExerciseSettingsDraft(exerciseId: "squat")
        draft.repsMin = 12
        draft.repsMax = 6
        draft.loadIncrementKg = 250
        draft.maxTestIntervalDays = 3
        let row = try #require(try makeStore(context).save(draft))
        #expect(row.repsMin == 12 && row.repsMax == 12)
        #expect(row.loadIncrementKg == 100)
        #expect(row.maxTestIntervalDays == 7)
        draft.repsMin = 0
        draft.repsMax = 400
        draft.loadIncrementKg = 0
        draft.maxTestIntervalDays = 90
        let wide = try #require(try makeStore(context).save(draft))
        #expect(wide.repsMin == 1 && wide.repsMax == 100 && wide.loadIncrementKg == nil && wide.maxTestIntervalDays == 56)
    }

    // MARK: Clearing the coach's switches

    @Test func clearingIgnoreKeepsTheReasonWhileASuppressionRemains() throws {
        let context = try makeContext()
        let row = ExerciseSettings(exerciseId: "squat", ignoreNextTarget: true,
                                   suppressWarnings: ["rir_drift"], reason: "Why")
        context.insert(row)
        try makeStore(context).clearIgnoreNextTarget("squat")
        #expect(!row.ignoreNextTarget && row.suppressWarnings == ["rir_drift"] && row.reason == "Why")
        #expect(row.hasRequiredReason && row.needsSync && row.deletedAt == nil)
    }

    @Test func clearingTheLastSwitchClearsTheReason() throws {
        let context = try makeContext()
        let row = ExerciseSettings(exerciseId: "squat", repsMin: 5, repsMax: 8, ignoreNextTarget: true,
                                   suppressWarnings: ["rir_drift", "e1rm_stall"], reason: "Why")
        context.insert(row)
        let store = makeStore(context)
        try store.clearSuppressedWarnings("squat")
        #expect(row.suppressWarnings.isEmpty && row.ignoreNextTarget && row.reason == "Why")
        try store.clearIgnoreNextTarget("squat")
        #expect(!row.ignoreNextTarget && row.reason == nil && row.hasRequiredReason)
        // The athlete's own rep range keeps the row alive.
        #expect(row.deletedAt == nil && row.repsMin == 5)
    }

    @Test func clearingTheOnlyRuleDeletesTheRow() throws {
        let context = try makeContext()
        let row = ExerciseSettings(exerciseId: "squat", suppressWarnings: ["no_deload_8w"], reason: "Why")
        context.insert(row)
        try makeStore(context).clearSuppressedWarnings("squat")
        #expect(row.deletedAt != nil && row.needsSync)
    }

    @Test func clearingOneSwitchOfARowWithNoReasonClearsBothSoNothingGetsStuck() throws {
        let context = try makeContext()
        let row = ExerciseSettings(exerciseId: "squat", repsMin: 5, repsMax: 8, ignoreNextTarget: true,
                                   suppressWarnings: ["rir_drift"], reason: nil)
        context.insert(row)
        #expect(!row.hasRequiredReason)
        try makeStore(context).clearIgnoreNextTarget("squat")
        #expect(!row.ignoreNextTarget && row.suppressWarnings.isEmpty && row.reason == nil)
        #expect(row.hasRequiredReason && row.needsSync && row.deletedAt == nil && row.repsMin == 5)

        let other = ExerciseSettings(exerciseId: "bench", ignoreNextTarget: true, suppressWarnings: ["e1rm_stall"], reason: " ")
        context.insert(other)
        try makeStore(context).clearSuppressedWarnings("bench")
        #expect(!other.ignoreNextTarget && other.suppressWarnings.isEmpty && other.reason == nil)
        #expect(other.deletedAt != nil)
    }

    @Test func savingDropsAStaleReasonWhenNoSwitchIsOn() throws {
        let context = try makeContext()
        let row = ExerciseSettings(exerciseId: "squat", repsMin: 5, repsMax: 8, reason: "Old switch")
        context.insert(row)
        var draft = ExerciseSettingsDraft(exerciseId: "squat", row: row)
        draft.preference = .prefer
        let saved = try #require(try makeStore(context).save(draft))
        #expect(saved.reason == nil && saved.preference == .prefer)
        // A reason that explains a live switch stays.
        let coach = ExerciseSettings(exerciseId: "bench", ignoreNextTarget: true, reason: "Why")
        context.insert(coach)
        var other = ExerciseSettingsDraft(exerciseId: "bench", row: coach)
        other.preference = .avoid
        #expect(try makeStore(context).save(other)?.reason == "Why")
    }

    @Test func clearingWithoutARowDoesNothing() throws {
        let context = try makeContext()
        try makeStore(context).clearIgnoreNextTarget("squat")
        try makeStore(context).clearSuppressedWarnings("squat")
        #expect(try context.fetch(FetchDescriptor<ExerciseSettings>()).isEmpty)
    }

    // MARK: Reading

    @Test func preferencesByExerciseSkipDeletedRowsAndNeutralOnes() throws {
        let context = try makeContext()
        context.insert(ExerciseSettings(exerciseId: "a", preference: .avoid))
        context.insert(ExerciseSettings(exerciseId: "b", preference: .prefer))
        context.insert(ExerciseSettings(exerciseId: "c", repsMin: 5))
        let gone = ExerciseSettings(exerciseId: "d", preference: .avoid)
        gone.deletedAt = t0
        context.insert(gone)
        #expect(ExerciseSettingsStore.preferences(in: context) == ["a": .avoid, "b": .prefer])
    }

    @Test func draftReadsTheRowsEditableFields() {
        let row = ExerciseSettings(exerciseId: "squat", repsMin: 5, repsMax: 8, loadIncrementKg: 2.5,
                                   preference: .prefer, maxTestIntervalDays: 21)
        let draft = ExerciseSettingsDraft(exerciseId: "squat", row: row)
        #expect(draft.repsMin == 5 && draft.repsMax == 8 && draft.loadIncrementKg == 2.5)
        #expect(draft.preference == .prefer && draft.maxTestIntervalDays == 21 && !draft.isAllDefault)
        #expect(ExerciseSettingsDraft(exerciseId: "squat", row: nil).isAllDefault)
    }
}

struct ExerciseSettingsSwitchTextTests {
    @Test func showsEachSwitchWithItsReason() {
        let row = ExerciseSettings(exerciseId: "pullup", ignoreNextTarget: true,
                                   suppressWarnings: ["equipment_missing", "rir_drift"], reason: "GTG policy")
        let lines = ExerciseSettingsSwitchLine.lines(for: row)
        #expect(lines.map(\.kind) == [.ignoreNextTarget, .suppressWarnings])
        #expect(lines.map(\.text) == ["Ignores next target: GTG policy",
                                      "Suppresses equipment warning, RIR drift: GTG policy"])
    }

    @Test func suppressedCodesReadAsPlainWords() {
        let row = ExerciseSettings(exerciseId: "x", suppressWarnings: ["equipment_missing", "e1rm_stall", "rir_drift", "no_deload_8w", "new_code"],
                                   reason: "r")
        #expect(ExerciseSettingsSwitchLine.lines(for: row).map(\.text)
            == ["Suppresses equipment warning, e1RM stall, RIR drift, 8-week deload, new_code: r"])
    }

    @Test func eachClearButtonSaysWhatItClears() {
        #expect(ExerciseSettingsSwitchLine.Kind.ignoreNextTarget.clearLabel == "Clear ignore next target")
        #expect(ExerciseSettingsSwitchLine.Kind.suppressWarnings.clearLabel == "Clear suppressed warnings")
    }

    @Test func noSwitchesNoLines() {
        #expect(ExerciseSettingsSwitchLine.lines(for: nil).isEmpty)
        #expect(ExerciseSettingsSwitchLine.lines(for: ExerciseSettings(exerciseId: "x", repsMin: 5)).isEmpty)
    }

    @Test func aMissingReasonStillNamesTheSwitch() {
        let row = ExerciseSettings(exerciseId: "x", ignoreNextTarget: true)
        #expect(ExerciseSettingsSwitchLine.lines(for: row).map(\.text) == ["Ignores next target"])
    }
}
