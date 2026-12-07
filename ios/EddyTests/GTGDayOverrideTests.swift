import Foundation
import Testing
@testable import Eddy

/// Issue #77: start a GTG program for a day its weekdays skip, or end it on a day it runs.
@Suite struct GTGDayOverrideTests {
    let tz = GTGTestSupport.sydney
    let id = UUID()
    /// Fri 2026-10-02 10:30 AEST.
    let friday = GTGTestSupport.utc("2026-10-02T00:30:00Z")

    func program(weekdays: Set<Int>, extra: Set<String> = [], off: Set<String> = []) -> GTGProgramSnapshot {
        var program = GTGProgramSnapshot(id: id, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: weekdays)
        program.extraDays = extra
        program.offDays = off
        return program
    }

    @Test func aStartedDayRunsOnAnUnscheduledWeekday() {
        let tuesdayOnly: Set<Int> = [2]
        #expect(GTGStats.dailyTarget(program(weekdays: tuesdayOnly), now: friday, timeZone: tz) == 0)
        #expect(GTGStats.dailyTarget(program(weekdays: tuesdayOnly, extra: ["2026-10-02"]), now: friday, timeZone: tz) == 9)
        // Another day's start does not count.
        #expect(GTGStats.dailyTarget(program(weekdays: tuesdayOnly, extra: ["2026-10-01"]), now: friday, timeZone: tz) == 0)
    }

    @Test func anEndedDayStopsAScheduledWeekday() {
        let everyDay = Set(1...7)
        #expect(GTGStats.dailyTarget(program(weekdays: everyDay, off: ["2026-10-02"]), now: friday, timeZone: tz) == 0)
        #expect(GTGStats.dailyTarget(program(weekdays: everyDay), now: friday, timeZone: tz) == 9)
        let status = GTGStats.today(for: [program(weekdays: everyDay, off: ["2026-10-02"])], now: friday, timeZone: tz)
        #expect(status.nextPrompt == nil)
    }

    @Test func aStartedDayPromptsToday() {
        let status = GTGStats.today(for: [program(weekdays: [2], extra: ["2026-10-02"])], now: friday, timeZone: tz)
        #expect(status.nextPrompt != nil)
    }

    @Test func theStoredOverrideExpiresWithTheDay() throws {
        let defaults = try #require(UserDefaults(suiteName: "GTGDayOverrideTests.\(UUID().uuidString)"))
        GTGDayOverrides.set(.start, for: id, day: "2026-10-02", defaults: defaults)
        #expect(GTGDayOverrides.mode(id, day: "2026-10-02", defaults: defaults) == .start)
        #expect(GTGDayOverrides.mode(id, day: "2026-10-03", defaults: defaults) == nil)
        GTGDayOverrides.set(.end, for: id, day: "2026-10-02", defaults: defaults)
        #expect(GTGDayOverrides.mode(id, day: "2026-10-02", defaults: defaults) == .end)
        GTGDayOverrides.set(nil, for: id, day: "2026-10-02", defaults: defaults)
        #expect(GTGDayOverrides.mode(id, day: "2026-10-02", defaults: defaults) == nil)
    }
}
