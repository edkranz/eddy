import Foundation
import Testing
@testable import Eddy

@Suite struct NotificationSchedulerTests {
    let tz = GTGTestSupport.sydney
    let pullID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D01")!
    let pushID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D02")!

    func program(_ id: UUID, start: String = "09:00", end: String = "12:00", every: Int = 60,
                 days: Set<Int> = [1, 2, 3, 4, 5, 6, 7]) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                           windowStart: start, windowEnd: end, intervalMin: every, weekdays: days)
    }
    func utc(_ s: String) -> Date { GTGTestSupport.utc(s) }

    @Test func inclusiveHourlyWindowAcrossTheSpringForwardWeekend() {
        // Fri 2 Oct 08:00 AEST; the horizon ends (exclusive) at Mon 5 Oct 09:00 AEDT.
        let prompts = NotificationScheduler.prompts(for: [program(pullID)], from: utc("2026-10-01T22:00:00Z"), timeZone: tz)
        #expect(prompts.count == 12) // 09,10,11,12 × Fri, Sat, Sun
        #expect(Array(prompts.prefix(4).map(\.fireDate)) == [
            utc("2026-10-01T23:00:00Z"), utc("2026-10-02T00:00:00Z"), utc("2026-10-02T01:00:00Z"), utc("2026-10-02T02:00:00Z"),
        ])
        #expect(prompts[4].fireDate == utc("2026-10-02T23:00:00Z")) // Sat 09:00 AEST
        #expect(prompts[8].fireDate == utc("2026-10-03T22:00:00Z")) // Sun 09:00 AEDT (+11)
    }

    @Test func pastPromptsAreNotScheduled() {
        // Fri 10:30 local → first prompt 11:00.
        let prompts = NotificationScheduler.prompts(for: [program(pullID)], from: utc("2026-10-02T00:30:00Z"), timeZone: tz)
        #expect(prompts.first?.fireDate == utc("2026-10-02T01:00:00Z"))
    }

    /// Spec §4 D: notifications hold only the due or next prompt per program and day, merged per instant; a hold moves
    /// a program's first prompt to the next one it would deliver.
    @Test func deliverableMergesAndHonoursHolds() {
        let a = program(pullID, end: "17:00"), b = program(pushID, end: "17:00")
        let now = utc("2026-10-06T21:00:00Z")   // Wed 08:00 AEDT
        let plain = NotificationScheduler.deliverable(for: [a, b], from: now, timeZone: tz, horizon: 86_400)
        #expect(plain == [GTGPrompt(fireDate: utc("2026-10-06T22:00:00Z"), programIDs: [pullID, pushID].sorted { $0.uuidString < $1.uuidString })])
        let held = NotificationScheduler.deliverable(for: [a, b], from: now, timeZone: tz, horizon: 86_400,
                                                     holds: [pullID: [DateInterval(start: utc("2026-10-06T21:30:00Z"), end: utc("2026-10-06T22:30:00Z"))]])
        #expect(held == [GTGPrompt(fireDate: utc("2026-10-06T22:00:00Z"), programIDs: [pushID]),
                         GTGPrompt(fireDate: utc("2026-10-06T23:00:00Z"), programIDs: [pullID])])
    }

    @Test func weekdaysFilterDays() {
        let prompts = NotificationScheduler.prompts(for: [program(pullID, days: [1, 2, 3, 4, 5])],
                                                    from: utc("2026-10-01T22:00:00Z"), timeZone: tz)
        #expect(prompts.count == 4) // Friday only; Monday 09:00 equals the exclusive horizon end
    }

    @Test func simultaneousProgramsMergeIntoOnePrompt() {
        let prompts = NotificationScheduler.prompts(
            for: [program(pullID, every: 60), program(pushID, every: 30)],
            from: utc("2026-10-01T22:00:00Z"), timeZone: tz, horizon: 6 * 3600)
        // 09:00–12:00: push every 30 (7 times), pull every 60 (4 times, all shared).
        #expect(prompts.count == 7)
        #expect(prompts[0].programIDs == [pullID, pushID])
        #expect(prompts[1].programIDs == [pushID])
    }

    @Test func windowsThatCrossMidnightOrAreEmptyProduceNothing() {
        let now = utc("2026-10-01T22:00:00Z")
        #expect(NotificationScheduler.prompts(for: [program(pullID, start: "22:00", end: "01:00")], from: now, timeZone: tz).isEmpty)
        #expect(NotificationScheduler.prompts(for: [program(pullID, start: "09:00", end: "09:00")], from: now, timeZone: tz).isEmpty)
        #expect(NotificationScheduler.prompts(for: [program(pullID, start: "9am", end: "17:00")], from: now, timeZone: tz).isEmpty)
    }

    @Test func springForwardSkipsNonexistentTimes() {
        // Sun 4 Oct 2026 00:00 AEST; 02:00–02:59 does not exist.
        let prompts = NotificationScheduler.prompts(
            for: [program(pullID, start: "01:00", end: "04:00", every: 30, days: [7])],
            from: utc("2026-10-03T14:00:00Z"), timeZone: tz, horizon: 24 * 3600)
        #expect(prompts.map(\.fireDate) == [
            utc("2026-10-03T15:00:00Z"), utc("2026-10-03T15:30:00Z"),
            utc("2026-10-03T16:00:00Z"), utc("2026-10-03T16:30:00Z"), utc("2026-10-03T17:00:00Z"),
        ])
    }

    @Test func fallBackFiresRepeatedTimeOnce() {
        // Sun 4 Apr 2027 00:00 AEDT; 02:00–02:59 happens twice.
        let prompts = NotificationScheduler.prompts(
            for: [program(pullID, start: "01:00", end: "04:00", every: 60, days: [7])],
            from: utc("2027-04-03T13:00:00Z"), timeZone: tz, horizon: 24 * 3600)
        #expect(prompts.map(\.fireDate) == [
            utc("2027-04-03T14:00:00Z"), utc("2027-04-03T15:00:00Z"), utc("2027-04-03T17:00:00Z"), utc("2027-04-03T18:00:00Z"),
        ])
    }

    @Test func limitKeepsTheSoonestPrompts() {
        let now = utc("2026-10-01T19:00:00Z")
        let dense = [program(pullID, start: "06:00", end: "22:00", every: 15)]
        let prompts = NotificationScheduler.prompts(for: dense, from: now, timeZone: tz)
        #expect(prompts.count == NotificationScheduler.maxGTGRequests)
        #expect(prompts.map(\.fireDate) == prompts.map(\.fireDate).sorted())
        #expect(prompts.first?.fireDate == utc("2026-10-01T20:00:00Z")) // 06:00 local
        #expect(prompts.allSatisfy { $0.fireDate < now.addingTimeInterval(NotificationScheduler.horizon) })
        #expect(NotificationScheduler.prompts(for: dense, from: now, timeZone: tz, limit: 0).isEmpty)
    }

    @Test func budgetLeavesHeadroomUnder64() {
        #expect(NotificationScheduler.budget(otherPending: 0) == 56)
        #expect(NotificationScheduler.budget(otherPending: 10) == 50)
        #expect(NotificationScheduler.budget(otherPending: 70) == 0)
    }

    @Test func activeWorkoutSuppressesTheRestOfTheLocalDay() {
        let now = utc("2026-10-02T00:30:00Z") // Fri 10:30 local
        let until = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: now.addingTimeInterval(-1800), now: now, timeZone: tz)
        #expect(until == utc("2026-10-02T14:00:00Z")) // Sat 00:00 local
        let prompts = NotificationScheduler.prompts(for: [program(pullID)], from: now, timeZone: tz, suppressUntil: until)
        #expect(prompts.first?.fireDate == utc("2026-10-02T23:00:00Z")) // Sat 09:00
        let stale = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: now.addingTimeInterval(-5 * 3600), now: now, timeZone: tz)
        #expect(stale == nil)
        #expect(NotificationScheduler.suppressUntil(activeWorkoutStartedAt: nil, now: now, timeZone: tz) == nil)
    }

    @Test func hhmmHelpers() {
        #expect(NotificationScheduler.minutes(fromHHMM: "07:05") == 425)
        #expect(NotificationScheduler.minutes(fromHHMM: "24:00") == nil)
        #expect(NotificationScheduler.minutes(fromHHMM: "7:05") == nil)
        #expect(NotificationScheduler.hhmm(fromMinutes: 425) == "07:05")
        #expect(NotificationScheduler.isoWeekday(1) == 7) // Calendar Sunday
        #expect(NotificationScheduler.isoWeekday(2) == 1) // Calendar Monday
    }
}
