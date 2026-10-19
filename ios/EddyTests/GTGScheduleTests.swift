import Foundation
import Testing
import UserNotifications
@testable import Eddy

/// The backend's `gtg-schedule.test.ts` reads the same fixture file, so the app's notifications and the engine's prompt
/// projection (gtg_fatigue, get_gtg_summary.next_prompt_at) agree on every adaptive prompt (notifications §9.8).
@Suite struct GTGScheduleTests {
    struct Case: Decodable {
        struct Program: Decodable {
            let window_start: String
            let window_end: String
            let interval_min: Int
            let weekdays: [Int]
            let schedule_mode: String
            let min_spacing_min: Int
            let paused_until: String?
        }
        struct Answer: Decodable {
            let at: String
            let status: String
            let program: String?
        }
        struct Day: Decodable {
            let date: String
            let target: Int
            let done: Int
            let short: Int
        }
        let name: String
        let timezone: String
        let program: Program
        let sets: [Answer]
        let from: String
        let to: String
        struct State: Decodable {
            let now: String
            let due: String?
            let upcoming: [String]
            let planned, done, still_fit, short: Int
        }
        let prompts: [String]
        let day: Day?
        let states: [State]?
    }

    static let programID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D01")!
    static let otherID = UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D02")!

    static func cases() throws -> [Case] {
        let url = try #require(Bundle(for: GTGScheduleBundleToken.self).url(forResource: "gtg-schedule-cases", withExtension: "json"))
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    static func snapshot(_ c: Case) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                           windowStart: c.program.window_start, windowEnd: c.program.window_end,
                           intervalMin: c.program.interval_min, weekdays: Set(c.program.weekdays),
                           pausedUntil: c.program.paused_until.flatMap(ISO8601.date(from:)),
                           scheduleMode: GTGScheduleMode(rawValue: c.program.schedule_mode) ?? .rest,
                           minSpacingMin: c.program.min_spacing_min)
    }

    static func sets(_ c: Case) throws -> [GTGSetSnapshot] {
        try c.sets.map {
            GTGSetSnapshot(programId: $0.program == "other" ? otherID : programID, reps: 5,
                           status: $0.status == "skipped" ? .skipped : .done, at: try #require(ISO8601.date(from: $0.at)))
        }
    }

    @Test func matchesTheServerFixtures() throws {
        let cases = try Self.cases()
        #expect(cases.count >= 20)
        for c in cases {
            let tz = try #require(TimeZone(identifier: c.timezone))
            let from = try #require(ISO8601.date(from: c.from))
            let to = try #require(ISO8601.date(from: c.to))
            let prompts = NotificationScheduler.prompts(for: [Self.snapshot(c)], from: from, timeZone: tz,
                                                        horizon: to.timeIntervalSince(from), limit: 500, sets: try Self.sets(c))
            #expect(prompts.map { ISO8601.string(from: $0.fireDate) } == c.prompts, "\(c.name)")
            if let day = c.day {
                let start = try #require(PlanTime.localDay(day.date, timeZone: tz))
                let schedule = GTGStats.daySchedule(Self.snapshot(c), sets: try Self.sets(c), now: start, timeZone: tz)
                #expect([schedule.target, schedule.done, schedule.short] as [Int] == [day.target, day.done, day.short], "\(c.name)")
            }
            for state in c.states ?? [] {
                let now = try #require(ISO8601.date(from: state.now))
                let s = GTGStats.dayState(Self.snapshot(c), sets: try Self.sets(c).filter { $0.at <= now }, now: now, timeZone: tz)
                #expect(s.due.map(ISO8601.string(from:)) == state.due, "\(c.name) at \(state.now)")
                #expect(s.upcoming.map(ISO8601.string(from:)) == state.upcoming, "\(c.name) at \(state.now)")
                #expect([s.planned, s.done, s.stillFit, s.short] as [Int] == [state.planned, state.done, state.still_fit, state.short],
                        "\(c.name) at \(state.now)")
            }
        }
    }

    /// Spec §4 D: a prompt inside a hold or a workout's suppression was never sent, so it is never due.
    @Test func dueSkipsHeldAndSuppressedPrompts() {
        let tz = GTGTestSupport.sydney
        let utc = GTGTestSupport.utc
        let program = GTGProgramSnapshot(id: Self.programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: Set(1...7),
                                         pausedUntil: nil, scheduleMode: .rest, minSpacingMin: 30)
        let held = GTGStats.dayState(program, sets: [], now: utc("2026-10-01T23:45:00Z"), timeZone: tz,
                                     holds: [Self.programID: [DateInterval(start: utc("2026-10-01T22:30:00Z"), end: utc("2026-10-01T23:30:00Z"))]])
        #expect(held.due == nil)
        #expect(held.upcoming.count == 8)
        #expect(held.stillFit == 8)
        let suppressed = GTGStats.dayState(program, sets: [], now: utc("2026-10-02T00:30:00Z"), timeZone: tz,
                                           suppressUntil: utc("2026-10-02T14:00:00Z"))
        #expect(suppressed.due == nil)
        #expect(suppressed.stillFit == 7)
        let plain = GTGStats.dayState(program, sets: [], now: utc("2026-10-02T00:30:00Z"), timeZone: tz)
        #expect(plain.due == utc("2026-10-01T23:00:00Z"))
        #expect(plain.stillFit == 7)
    }

    @Test func theNextPromptFollowsTheLastSet() {
        let tz = GTGTestSupport.sydney
        let program = GTGProgramSnapshot(id: Self.programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: Set(1...7))
        let now = GTGTestSupport.utc("2026-10-06T22:31:00Z") // Wed 09:31 AEDT
        let set = GTGSetSnapshot(programId: Self.programID, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-06T22:30:00Z"))
        // Nothing logged: the 09:00 prompt is still due (spec §4 D), so nothing more comes today; Thursday's first is next.
        #expect(GTGStats.nextPrompt(for: [program], now: now, timeZone: tz) == GTGTestSupport.utc("2026-10-07T22:00:00Z"))
        #expect(GTGStats.nextPrompt(for: [program], now: now, timeZone: tz, sets: [set]) == GTGTestSupport.utc("2026-10-06T23:30:00Z"))
        // The same schedule honours holds: a hold until 11:00 drops 10:30, so the next is 11:30.
        let holds = [Self.programID: [DateInterval(start: now, end: GTGTestSupport.utc("2026-10-07T00:00:00Z"))]]
        #expect(GTGStats.nextPrompt(for: [program], now: now, timeZone: tz, holds: holds, sets: [set])
            == GTGTestSupport.utc("2026-10-07T00:30:00Z"))
        // And an open workout suppresses the rest of the local day.
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: now, now: now, timeZone: tz)
        #expect(GTGStats.nextPrompt(for: [program], now: now, timeZone: tz, suppressUntil: suppress, sets: [set])
            == GTGTestSupport.utc("2026-10-07T22:00:00Z")) // Thu 09:00: tomorrow has no set yet
    }

    @Test func anOldProgramWithoutTheColumnsIsRestBased() {
        let program = GTGProgramSnapshot(id: Self.programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: Set(1...7))
        #expect(program.scheduleMode == .rest)
        #expect(program.minSpacingMin == 30)
        #expect(GTGSchedule.effectiveMinSpacing(program) == 30)
        let short = GTGProgramSnapshot(id: Self.programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                       windowStart: "09:00", windowEnd: "17:00", intervalMin: 20, weekdays: Set(1...7))
        #expect(GTGSchedule.effectiveMinSpacing(short) == 20)
        #expect(GTGSchedule.clampedMinSpacing(5) == 10)
        #expect(GTGSchedule.clampedMinSpacing(900) == 240)
    }

    // MARK: Answers (§9.3)

    @Test func answersConflictLikeTheServer() {
        let t = { (hhmm: String) in GTGTestSupport.utc("2026-10-07T\(hhmm):00Z") }
        // The same prompt twice.
        #expect(GTGSchedule.answersConflict(promptAt: t("00:00"), at: t("00:05"), otherPromptAt: t("00:00"), otherAt: t("00:01")))
        // Two devices with different prompts for one slot, either order.
        #expect(GTGSchedule.answersConflict(promptAt: t("00:00"), at: t("00:22"), otherPromptAt: t("00:20"), otherAt: t("00:21")))
        #expect(GTGSchedule.answersConflict(promptAt: t("00:20"), at: t("00:21"), otherPromptAt: t("00:00"), otherAt: t("00:22")))
        // Consecutive prompts answered in turn.
        #expect(!GTGSchedule.answersConflict(promptAt: t("01:30"), at: t("01:31"), otherPromptAt: t("00:00"), otherAt: t("00:30")))
        // A set without a prompt logged between the prompt and its answer.
        #expect(GTGSchedule.answersConflict(promptAt: t("00:00"), at: t("00:40"), otherPromptAt: nil, otherAt: t("00:15")))
        #expect(!GTGSchedule.answersConflict(promptAt: t("00:20"), at: t("00:40"), otherPromptAt: nil, otherAt: t("00:15")))
    }

    @Test func promptsALaterSetAnsweredAreStale() throws {
        let a = Self.programID
        let b = Self.otherID
        let prompt = GTGTestSupport.utc("2026-10-06T23:00:00Z")
        func request(_ id: String, _ programs: [UUID], promptAt: Date?) throws -> UNNotificationRequest {
            let items = programs.map { GTGPromptProgram(programId: $0, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5) }
            let content = try #require(GTGNotificationContent.content(for: items, promptAt: promptAt))
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        let requests = [
            try request("gtg.1", [a], promptAt: prompt),
            try request("gtg.2", [a, b], promptAt: prompt),          // merged: b has no later set
            try request("gtgsnooze.3", [a], promptAt: prompt),
            try request("gtgtest.4", [a], promptAt: nil),            // no prompt_at: never stale
            try request("eddy.rest-timer", [a], promptAt: prompt),   // not GTG
        ]
        let later = GTGSetSnapshot(programId: a, reps: 5, status: .done, at: prompt.addingTimeInterval(20 * 60))
        let earlier = GTGSetSnapshot(programId: b, reps: 5, status: .skipped, at: prompt.addingTimeInterval(-60))
        #expect(GTGSchedule.staleIdentifiers(requests, sets: [later, earlier]) == ["gtg.1", "gtgsnooze.3"])
        #expect(GTGSchedule.staleIdentifiers(requests, sets: []).isEmpty)
    }

    // MARK: Copy

    @Test func modeCopy() {
        var program = GTGProgramSnapshot(id: Self.programID, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: Set(1...7))
        #expect(GTGProgramSummary.promptsPerDay(program) == 9)
        #expect(GTGProgramSummary.mode(program, setsPerDay: 9) == "Rest-based · next prompt 60 min after your last set")
        #expect(GTGProgramSummary.modeChoice(.fitWindow, promptsPerDay: 9) == "Re-space to get all 9 sets in")
        program.scheduleMode = .fitWindow
        #expect(GTGProgramSummary.mode(program, setsPerDay: 9) == "Fit the window · 9 sets a day, at least 30 min apart")
        let short = GTGDaySchedule(prompts: [], target: 9, done: 1, short: 2)
        #expect(GTGProgramSummary.shortNote(program, schedule: short) == "2 sets won't fit before 17:00 at 30 min apart")
        #expect(GTGProgramSummary.shortNote(program, schedule: GTGDaySchedule(prompts: [], target: 9, done: 1, short: 0)) == nil)
        program.scheduleMode = .rest
        #expect(GTGProgramSummary.shortNote(program, schedule: short) == nil)
    }
}

private final class GTGScheduleBundleToken {}
