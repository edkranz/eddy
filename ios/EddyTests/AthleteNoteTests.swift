import Foundation
import SwiftData
import Testing
@testable import Eddy

/// #43 - Athlete form notes: the standing note the athlete writes on an exercise, synced for the coach to read.
@MainActor
struct AthleteNoteTests {
    @Test func theNoteSavesSyncsAndRestartsTheCoachsAcknowledgement() throws {
        let context = try makeContext()
        let store = ExerciseSettingsStore(context: context, clock: { t0 })
        var draft = ExerciseSettingsDraft(exerciseId: "hanging-leg-raise")
        draft.athleteNote = "  Slight knee bend, controlled swing  "
        let row = try #require(try store.save(draft))
        #expect(row.athleteNote == "Slight knee bend, controlled swing")
        #expect(row.athleteNoteAt == t0 && row.athleteNoteAckAt == nil && row.needsSync)
        #expect(row.toRow()["athlete_note"] == .string("Slight knee bend, controlled swing"))

        row.athleteNoteAckAt = t0
        draft.athleteNote = "Straight legs now"
        _ = try store.save(draft)
        #expect(row.athleteNoteAckAt == nil)
    }

    @Test func theInnerSpaceOfANoteSurvivesCommit() throws {
        #expect(ExerciseSettingsDraft.normalizedNote("slight ") == "slight")
        #expect(ExerciseSettingsDraft.normalizedNote("slight knee ") == "slight knee")
        #expect(ExerciseSettingsDraft.normalizedNote("   ") == nil)
        let context = try makeContext()
        let store = ExerciseSettingsStore(context: context, clock: { t0 })
        var draft = ExerciseSettingsDraft(exerciseId: "dips")
        draft.athleteNote = "slight knee"
        #expect(try store.save(draft)?.athleteNote == "slight knee")
    }

    @Test func aNoteAloneKeepsTheRowAndClearingItDeletesIt() throws {
        let context = try makeContext()
        let store = ExerciseSettingsStore(context: context, clock: { t0 })
        var draft = ExerciseSettingsDraft(exerciseId: "dips")
        draft.athleteNote = "Elbows flared"
        #expect(!draft.isAllDefault)
        _ = try store.save(draft)
        draft.athleteNote = ""
        #expect(draft.isAllDefault)
        #expect(try store.save(draft) == nil)
        #expect(try ExerciseSettings.forExercise("dips", in: context) == nil)
    }

    @Test func theCoachsClearArrivesFromSync() throws {
        let context = try makeContext()
        let s = ExerciseSettings(exerciseId: "dips", now: t0)
        s.athleteNote = "Elbows flared"
        s.athleteNoteAt = t0
        var row = s.toRow()
        row["server_seq"] = .number(3)
        try ExerciseSettings.apply(row: row, in: context)
        var cleared = row
        cleared["athlete_note"] = .null
        cleared["athlete_note_at"] = .null
        cleared["updated_at"] = .string(ISO8601.string(from: t0.addingTimeInterval(60)))
        try ExerciseSettings.apply(row: cleared, in: context)
        let applied = try #require(try ExerciseSettings.forExercise("dips", in: context))
        #expect(applied.athleteNote == nil && applied.athleteNoteAt == nil)
    }
}
