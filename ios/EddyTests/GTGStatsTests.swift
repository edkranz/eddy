import Foundation
import Testing
@testable import Eddy

@Suite struct GTGStatsTests {
    let tz = GTGTestSupport.sydney
    let program = UUID()
    let other = UUID()
    func snap(_ iso: String, reps: Int = 5, status: GTGSetStatus = .done, programId: UUID? = nil) -> GTGSetSnapshot {
        GTGSetSnapshot(programId: programId ?? program, reps: reps, status: status, at: GTGTestSupport.utc(iso))
    }

    @Test func daySummariesBucketByLocalDayNewestFirst() {
        let now = GTGTestSupport.utc("2026-10-01T23:00:00Z") // Fri 09:00 local
        let sets = [
            snap("2026-10-01T13:59:00Z", reps: 4),                 // Thu 23:59 local
            snap("2026-10-01T14:00:00Z", reps: 6),                 // Fri 00:00 local
            snap("2026-10-01T22:00:00Z", reps: 0, status: .skipped),
            snap("2026-10-01T22:30:00Z", reps: 9, programId: other),
        ]
        let days = GTGStats.daySummaries(sets, programId: program, now: now, days: 3, timeZone: tz)
        #expect(days == [
            GTGDaySummary(date: "2026-10-02", sets: 1, reps: 6, skipped: 1),
            GTGDaySummary(date: "2026-10-01", sets: 1, reps: 4, skipped: 0),
            GTGDaySummary(date: "2026-09-30", sets: 0, reps: 0, skipped: 0),
        ])
        #expect(GTGStats.today(sets, programId: nil, now: now, timeZone: tz) ==
                GTGDaySummary(date: "2026-10-02", sets: 2, reps: 15, skipped: 1))
    }

    @Test func nextPromptUsesTheScheduler() {
        let snapshot = GTGProgramSnapshot(id: program, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                          windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
        let now = GTGTestSupport.utc("2026-10-01T22:30:00Z") // 08:30 local, before the first prompt (none due yet)
        #expect(GTGStats.nextPrompt(for: [snapshot], now: now, timeZone: tz) == GTGTestSupport.utc("2026-10-01T23:00:00Z"))
        #expect(GTGStats.nextPrompt(for: [], now: now, timeZone: tz) == nil)
    }

    @Test func trainingStateDecodesGTGEntriesWithWarnings() throws {
        let json = TrainingStateTests.json.replacingOccurrences(of: "\"gtg\": []", with: """
        "gtg": [{ "program_id": "p1", "exercise_id": "pullups", "sets_today": 2, "reps_today": 10, "warning": "lats projected 80% recovered" }]
        """)
        let state = try TrainingState.decode(Data(json.utf8))
        #expect(state.gtg == [TrainingState.GtgState(programId: "p1", exerciseId: "pullups", setsToday: 2, repsToday: 10,
                                                     warning: "lats projected 80% recovered")])
    }
}
