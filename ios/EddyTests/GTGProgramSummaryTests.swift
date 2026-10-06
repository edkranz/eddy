import Foundation
import Testing
@testable import Eddy

@Suite struct GTGProgramSummaryTests {
    func program(reps: Int = 5, start: String = "09:00", end: String = "17:00", interval: Int = 60,
                 weekdays: Set<Int> = [1, 2, 3, 4, 5]) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: reps,
                           windowStart: start, windowEnd: end, intervalMin: interval, weekdays: weekdays)
    }

    @Test func daysNameCommonSetsAndListTheRestInWeekOrder() {
        #expect(GTGProgramSummary.days([1, 2, 3, 4, 5]) == "Weekdays")
        #expect(GTGProgramSummary.days(Set(1...7)) == "Every day")
        #expect(GTGProgramSummary.days([6, 7]) == "Weekends")
        #expect(GTGProgramSummary.days([5, 1, 3]) == "Mon Wed Fri")
        #expect(GTGProgramSummary.days([9, 2]) == "Tue")
    }

    @Test func scheduleShowsRepsWindowAndDays() {
        let p = program(reps: 3, start: "08:30", end: "18:00", weekdays: [6, 7])
        #expect(GTGProgramSummary.schedule(p) == "3 reps · 08:30–18:00 · Weekends")
        #expect(GTGProgramSummary.repsAndWindow(p) == "3 reps · 08:30–18:00")
    }

    @Test func detailAddsTheInterval() {
        #expect(GTGProgramSummary.detail(program(interval: 45)) == "5 reps · 09:00–17:00 every 45 min · Weekdays")
    }

    @Test func todayCountsSetsAndReps() {
        #expect(GTGProgramSummary.today(GTGDaySummary(date: "2026-10-06", sets: 2, reps: 10, skipped: 1))
                == "2 sets · 10 reps today")
        #expect(GTGProgramSummary.today(GTGDaySummary(date: "2026-10-06", sets: 1, reps: 1, skipped: 0))
                == "1 set · 1 rep today")
    }
}
