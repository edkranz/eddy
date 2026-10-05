import Foundation
import SwiftData
import Testing
@testable import Eddy

/// "Log effort (RIR)" is off by default; it lives in the synced `user_settings.preferences.track_rir`.
@MainActor
struct TrackRIRTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func offByDefaultAndStoredInSyncedPreferences() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        #expect(try store.settings().tracksRIR == false)
        try store.setTracksRIR(true)
        let s = try store.settings()
        #expect(s.tracksRIR)
        #expect(s.needsSync)
        #expect(s.toRow()["preferences"] == .object(["track_rir": .bool(true)]))
    }

    @Test func keepsOtherPreferences() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.preferences = Data(#"{"coach_notes":"x","days_per_week":4}"#.utf8) }
        try store.setTracksRIR(true)
        try store.setTracksRIR(false)
        let prefs = try store.settings().toRow()["preferences"]
        #expect(prefs == .object(["coach_notes": .string("x"), "days_per_week": .number(4), "track_rir": .bool(false)]))
    }

    @Test func textDropsRIRWhenOff() {
        let kg = UnitFormatter(system: .metric)
        let set = TemplateSet(type: .normal, repsMin: 6, repsMax: 10, weightKg: 60, rirTarget: 2)
        #expect(set.label(formatter: kg, showRIR: false) == "6–10 reps · 60 kg")
        #expect(TemplateItem(exerciseId: "b", sets: [set, set]).setLines(formatter: kg, showRIR: false) == ["2 × 6–10 reps · 60 kg"])
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 60, reps: 8, rir: 2), tracking: .weightReps, formatter: kg,
                                             showRIR: false) == "60 kg × 8")
        #expect(RoutineDetailView.describe(TemplateItem(exerciseId: "b", restS: 90, sets: [set]), showRIR: false) == "1 × 6–10 · rest 1:30")
        #expect(RoutineDetailView.describe(TemplateItem(exerciseId: "b", restS: 90, sets: [set])) == "1 × 6–10 @2 · rest 1:30")
    }
}
