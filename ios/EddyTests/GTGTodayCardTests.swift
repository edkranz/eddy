import Foundation
import Testing
import UserNotifications
@testable import Eddy

/// The Today GTG card's numbers: a countdown that honours holds, pauses and an open workout, today's target, which
/// programs show, and the feedback switches.
@Suite struct GTGTodayCardTests {
    let tz = GTGTestSupport.sydney
    let id = UUID()
    /// Fri 2026-10-02 10:30 in Sydney (AEST, +10).
    let now = GTGTestSupport.utc("2026-10-02T00:30:00Z")

    func program(pausedUntil: Date? = nil, weekdays: Set<Int> = Set(1...7)) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id, exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5, windowStart: "09:00",
                           windowEnd: "17:00", intervalMin: 60, weekdays: weekdays, pausedUntil: pausedUntil)
    }

    @Test func nextPromptHonoursHoldsPausesAndAnOpenWorkout() {
        // A set at 10:29, so nothing is due and the rest-based prompts run 11:29, 12:29 …
        let sets = [GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-02T00:29:00Z"))]
        #expect(GTGStats.nextPrompt(for: [program()], now: now, timeZone: tz, sets: sets) == GTGTestSupport.utc("2026-10-02T01:29:00Z"))
        // Held 10:45–13:30: the 11:29, 12:29 and 13:29 prompts are skipped.
        let hold = DateInterval(start: GTGTestSupport.utc("2026-10-02T00:45:00Z"), end: GTGTestSupport.utc("2026-10-02T03:30:00Z"))
        #expect(GTGStats.nextPrompt(for: [program()], now: now, timeZone: tz, holds: [id: [hold]], sets: sets)
                == GTGTestSupport.utc("2026-10-02T04:29:00Z"))
        // Paused until 15:30.
        #expect(GTGStats.nextPrompt(for: [program(pausedUntil: GTGTestSupport.utc("2026-10-02T05:30:00Z"))], now: now, timeZone: tz,
                                    sets: sets)
                == GTGTestSupport.utc("2026-10-02T06:29:00Z"))
        // A workout suppresses prompts until midnight: the next is tomorrow 09:00.
        #expect(GTGStats.nextPrompt(for: [program()], now: now, timeZone: tz,
                                    suppressUntil: GTGTestSupport.utc("2026-10-02T14:00:00Z"), sets: sets)
                == GTGTestSupport.utc("2026-10-02T23:00:00Z"))
    }

    /// perf M1: stopping once `limit` prompts are found before the next day changes no result.
    @Test func theEarlyExitKeepsTheResult() {
        let other = GTGProgramSnapshot(id: UUID(), exerciseId: "dips", exerciseName: "Dips", repsPerSet: 8, windowStart: "07:30",
                                       windowEnd: "21:00", intervalMin: 45, weekdays: [2, 5])
        let cases: [[GTGProgramSnapshot]] = [
            [program()], [program(weekdays: [3])], [program(pausedUntil: now.addingTimeInterval(3 * 86_400))],
            [program(), other], [program(weekdays: [7]), other],
        ]
        for programs in cases {
            let all = NotificationScheduler.prompts(for: programs, from: now, timeZone: tz, horizon: 8 * 86_400, limit: 10_000)
            for limit in [1, 3, 20] {
                #expect(NotificationScheduler.prompts(for: programs, from: now, timeZone: tz, horizon: 8 * 86_400, limit: limit)
                        == Array(all.prefix(limit)))
            }
        }
    }

    /// Spec §4 C: "3 done · 3 more fit · 9 planned" once the day can no longer reach its plan; otherwise as before.
    @Test func progressTextShowsWhatStillFits() {
        #expect(GTGProgressText.sets(done: 3, stillFit: 3, planned: 9) == "3 done · 3 more fit · 9 planned")
        #expect(GTGProgressText.sets(done: 0, stillFit: 6, planned: 9) == "0 done · 6 more fit · 9 planned")
        #expect(GTGProgressText.sets(done: 4, stillFit: 5, planned: 9) == "4/9 sets")
        #expect(GTGProgressText.sets(done: 6, stillFit: 0, planned: 9) == "6/9 sets")
        #expect(GTGProgressText.sets(done: 4, stillFit: nil, planned: 9) == "4/9 sets")
        #expect(GTGProgressText.sets(done: 4, stillFit: nil, planned: nil) == "4 sets")
        #expect(GTGProgressText.sets(done: 1, stillFit: nil, planned: nil) == "1 set")
        #expect(GTGProgressText.sets(done: 4, stillFit: 2, planned: 0) == "4 sets")
        #expect(GTGTodayCard.shortProgress(GTGDaySummary(date: "2026-10-02", sets: 3, reps: 15, skipped: 0), target: 9, stillFit: 3)
                == "3 done · 3 more fit · 9 planned")
    }

    /// Spec §4 D: a passed prompt is due (it holds), a future one counts down, and an ended day says so.
    @Test func headerHoldsADuePrompt() {
        let nine = GTGTestSupport.utc("2026-10-01T23:00:00Z")
        #expect(GTGTodayCard.headerState(prompt: nine, now: now, dayOver: nil) == .due(since: nine))
        let eleven = GTGTestSupport.utc("2026-10-02T01:00:00Z")
        #expect(GTGTodayCard.headerState(prompt: eleven, now: now, dayOver: nil) == .countdown(to: eleven))
        #expect(GTGTodayCard.headerState(prompt: nil, now: now, dayOver: "Done for today · 6 of 9 planned")
                == .over("Done for today · 6 of 9 planned"))
        #expect(GTGTodayCard.headerState(prompt: nil, now: now, dayOver: nil) == .none)
        #expect(GTGTodayCard.dueText(since: nine, timeZone: tz) == "Due since " + nine.eddyTime(in: tz))
    }

    /// Spec §4 C: an ended day short of its plan is not a failure: several programs read "Done for today · 6 of 9
    /// planned". One program keeps the header at "Done for today" (#26 - GTG card gap) and its row carries the count.
    @Test func dayOverSaysDoneOutOfPlanned() {
        #expect(GTGTodayCard.dayOver(isDone: true, done: 9, planned: 9, programCount: 2) == "Done for today")
        #expect(GTGTodayCard.dayOver(isDone: true, done: 6, planned: 9, programCount: 2) == "Done for today · 6 of 9 planned")
        #expect(GTGTodayCard.dayOver(isDone: false, done: 3, planned: 9, programCount: 2) == nil)
        #expect(GTGTodayCard.dayOver(isDone: true, done: 6, planned: 9, programCount: 1) == "Done for today")
        #expect(GTGTodayCard.dayOver(isDone: false, done: 3, planned: 9, programCount: 1) == nil)
    }

    @Test func aSingleProgramsRowSaysHowManyWerePlannedOnceTheDayIsOver() {
        #expect(GTGTodayCard.plannedSuffix(isDone: true, done: 3, planned: 5, programCount: 1) == " · 3 of 5 planned")
        #expect(GTGTodayCard.plannedSuffix(isDone: true, done: 5, planned: 5, programCount: 1) == nil)
        #expect(GTGTodayCard.plannedSuffix(isDone: false, done: 3, planned: 5, programCount: 1) == nil)
        #expect(GTGTodayCard.plannedSuffix(isDone: true, done: 3, planned: 5, programCount: 2) == nil)
        #expect(GTGTodayCard.plannedSuffix(isDone: true, done: 0, planned: 0, programCount: 1) == nil)
    }

    @MainActor @Test func lookupsCarryDueAndStillFit() {
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil)
        let values = GTGTodayLookups.compute(input: input, now: now, programIds: [id], perProgram: true)
        #expect(values.dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))
        #expect(values.next == nil)
        #expect(values.dayStates[id]?.stillFit == 7)
        #expect(values.dayStates[id]?.planned == 9)
    }

    @MainActor @Test func theCardLooksUpTheScheduleOncePerMinuteAndInput() {
        let other = GTGProgramSnapshot(id: UUID(), exerciseId: "dips", exerciseName: "Dips", repsPerSet: 8,
                                       windowStart: "09:00", windowEnd: "17:00", intervalMin: 30, weekdays: Set(1...7))
        let input = GTGScheduleInput(programs: [program(), other], timeZone: tz, activeWorkoutStartedAt: nil)
        let ids: Set<UUID> = [id, other.id]
        let memo = RenderMemo<GTGTodayLookups.Key, GTGTodayLookups.Values>()
        func values(version: Int, minute: Date) -> GTGTodayLookups.Values {
            memo.value(for: .init(inputVersion: version, minute: minute, programIds: ids, perProgram: true)) {
                GTGTodayLookups.compute(input: input, now: minute, programIds: ids, perProgram: true)
            }
        }
        let first = values(version: 1, minute: now)
        for _ in 0..<50 { _ = values(version: 1, minute: now) }   // redraws
        #expect(memo.computes == 1)
        #expect(first.next == input.today(now: now, programIds: ids).nextPrompt)
        #expect(input.today(now: now, programIds: ids).dueSince == GTGTestSupport.utc("2026-10-01T23:00:00Z"))   // 09:00, unanswered
        #expect(first.nextByProgram[id] == input.today(now: now, programIds: [id]).nextPrompt)
        #expect(first.targets[id] == GTGStats.dailyTarget(program(), now: now, timeZone: tz))
        _ = values(version: 1, minute: now.addingTimeInterval(60))   // the next minute
        _ = values(version: 2, minute: now.addingTimeInterval(60))   // a set was logged: the input reloaded
        #expect(memo.computes == 3)
    }

    /// The fix for "Next ignores holds": the schedule input's next prompt comes after a hold before a planned session.
    @Test func scheduleInputNextPromptSkipsAHoldBeforeAPlannedSession() {
        let plan = GTGHoldPlan(id: UUID(), name: "Pull day", date: "2026-10-02", startTime: "17:30",
                               mainExerciseIds: ["pullups"], fatigueExerciseIds: [])
        let sets = [GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-02T03:09:00Z"))]   // 13:09
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, holdPlans: [plan],
                                     primaryMuscles: ["pullups": ["lats"]], recentSets: sets)
        // 13:10: held from 13:30 (4 h before 17:30) to 19:30, so 14:09–16:09 are skipped: next is tomorrow 09:00.
        let afternoon = GTGTestSupport.utc("2026-10-02T03:10:00Z")
        #expect(input.nextPrompt(now: afternoon) == GTGTestSupport.utc("2026-10-02T23:00:00Z"))
        #expect(input.nextPrompt(now: afternoon, programIds: []) == nil)
        var off = input
        off.prefs.gtgPauseBeforeSessions = false
        #expect(off.nextPrompt(now: afternoon) == GTGTestSupport.utc("2026-10-02T04:09:00Z"))
    }

    /// The GTG day Live Activity shows the same target and the same hold-aware next prompt as the Today card: held to
    /// the end of today's window, none (tomorrow's 09:00 is not counted down to).
    @MainActor @Test func dayActivityStateCarriesTheTargetAndTheHeldNextPrompt() {
        let plan = GTGHoldPlan(id: UUID(), name: "Pull day", date: "2026-10-02", startTime: "17:30",
                               mainExerciseIds: ["pullups"], fatigueExerciseIds: [])
        let sets = [GTGSetSnapshot(programId: id, reps: 5, status: .done, at: GTGTestSupport.utc("2026-10-01T23:30:00Z"))]
        let input = GTGScheduleInput(programs: [program()], timeZone: tz, activeWorkoutStartedAt: nil, holdPlans: [plan],
                                     primaryMuscles: ["pullups": ["lats"]], recentSets: sets)
        let state = GTGDayActivityController.state(input: input, now: GTGTestSupport.utc("2026-10-02T03:40:00Z"))
        #expect(state.programs.first?.targetSets == 9)
        #expect(state.programs.first?.setsToday == 1)
        #expect(state.heldUntil == GTGTestSupport.utc("2026-10-02T09:30:00Z"))
        #expect(state.nextPromptAt == nil)
        // The 10:30 prompt was sent before the hold and never answered: it is due.
        #expect(state.dueSince == GTGTestSupport.utc("2026-10-02T00:30:00Z"))
        #expect(input.nextPrompt(now: GTGTestSupport.utc("2026-10-02T03:40:00Z")) == GTGTestSupport.utc("2026-10-02T23:00:00Z"))
        #expect(state.finishedSummary == nil)   // 1 of 9 and held: not done
        #expect(GTGDayActivityNow.progress(state.programs[0]) == "1 done · 4 more fit · 9 planned · 5 reps")
    }

    @Test func dailyTargetCountsTodaysWindowPrompts() {
        #expect(GTGStats.dailyTarget(program(), now: now, timeZone: tz) == 9)
        #expect(GTGStats.dailyTarget(program(weekdays: [1, 2, 3, 4]), now: now, timeZone: tz) == 0)   // Friday is 5
    }

    @Test func dueTodaySkipsOffDaysAndPausesThatLastPastTheWindow() {
        #expect(GTGStats.dueToday([program()], now: now, timeZone: tz).count == 1)
        #expect(GTGStats.dueToday([program(weekdays: [6, 7])], now: now, timeZone: tz).isEmpty)
        // "Pause until tomorrow" (next local midnight) hides it for today.
        #expect(GTGStats.dueToday([program(pausedUntil: GTGTestSupport.utc("2026-10-02T14:00:00Z"))], now: now, timeZone: tz).isEmpty)
        // A pause that ends inside today's window keeps it.
        #expect(GTGStats.dueToday([program(pausedUntil: GTGTestSupport.utc("2026-10-02T02:00:00Z"))], now: now, timeZone: tz).count == 1)
        // A pause in the past is no pause.
        #expect(GTGStats.dueToday([program(pausedUntil: GTGTestSupport.utc("2026-10-01T02:00:00Z"))], now: now, timeZone: tz).count == 1)
    }

    @Test func countdownText() {
        #expect(GTGStats.countdown(to: now.addingTimeInterval(42 * 60 + 5), now: now) == "42:05")
        #expect(GTGStats.countdown(to: now.addingTimeInterval(3_725), now: now) == "1:02:05")
        #expect(GTGStats.countdown(to: now.addingTimeInterval(-5), now: now) == "0:00")
    }

    @MainActor @Test func cardProgressReadsAgainstTheTarget() {
        let day = GTGDaySummary(date: "2026-10-02", sets: 4, reps: 20, skipped: 0)
        #expect(GTGTodayCard.progress(day, target: 9, repsPerSet: 5) == "4/9 sets · 20/45 reps today")
        #expect(GTGTodayCard.progress(day, target: 0, repsPerSet: 5) == "4 sets · 20 reps today")
        // Today's card shows only the sets; VoiceOver keeps the full line.
        #expect(GTGTodayCard.shortProgress(day, target: 9) == "4/9 sets")
        #expect(GTGTodayCard.shortProgress(day, target: 0) == "4 sets")
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: tz)
        let later = GTGTestSupport.utc("2026-10-02T04:00:00Z")
        #expect(GTGTodayCard.when(later, now: now, timeZone: tz) == later.formatted(style))
        // Another day names the weekday first.
        let tomorrow = GTGTestSupport.utc("2026-10-02T23:00:00Z")
        #expect(GTGTodayCard.when(tomorrow, now: now, timeZone: tz).hasSuffix(" " + tomorrow.formatted(style)))
    }

    // MARK: Sounds and haptics (this iPhone)

    @MainActor @Test func soundsKeyIsTheSoundPlayersKey() {
        #expect(FeedbackSettings.soundsKey == SoundEffects.enabledKey)
    }

    @Test func feedbackSwitchesDefaultOnAndFollowTheStoredValue() throws {
        let defaults = try #require(UserDefaults(suiteName: "eddy.tests.feedback.\(UUID().uuidString)"))
        #expect(FeedbackSettings.soundsEnabled(defaults))
        #expect(FeedbackSettings.hapticsEnabled(defaults))
        defaults.set(false, forKey: FeedbackSettings.soundsKey)
        defaults.set(false, forKey: FeedbackSettings.hapticsKey)
        #expect(!FeedbackSettings.soundsEnabled(defaults))
        #expect(!FeedbackSettings.hapticsEnabled(defaults))
    }

    @MainActor @Test func restOverSoundFollowsTheAlertSetting() {
        #expect(SystemRestAlertPresenter.content(detail: "", config: RestAlertConfig(silent: true)).sound == nil)
        #expect(SystemRestAlertPresenter.content(detail: "", config: RestAlertConfig(eddySound: true)).sound != nil)
        #expect(SystemRestAlertPresenter.content(detail: "", config: RestAlertConfig(eddySound: false)).sound != nil)
    }
}
