import Foundation
import Testing
import UserNotifications
@testable import Eddy

@Suite struct GTGNotificationContentTests {
    let tz = GTGTestSupport.sydney
    let pull = GTGProgramSnapshot(id: UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D01")!, exerciseId: "pullups",
                                  exerciseName: "Pull-ups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
    let push = GTGProgramSnapshot(id: UUID(uuidString: "01928F3E-5C1A-7B2C-8D3E-4F5A6B7C8D02")!, exerciseId: "pushups",
                                  exerciseName: "Push-ups", repsPerSet: 8, windowStart: "09:00", windowEnd: "17:00",
                                  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])

    @Test func categoryHasDoneOtherSnoozeAndSkipInOrder() throws {
        let category = GTGNotificationContent.category()
        #expect(category.identifier == "GTG_PROMPT")
        #expect(category.actions.map(\.identifier) == ["GTG_DONE", "GTG_OTHER", "GTG_SNOOZE", "GTG_SKIP"])
        let other = try #require(category.actions[1] as? UNTextInputNotificationAction)
        #expect(other.title == "Other reps…")
        #expect(category.actions[2].title == "Snooze 15 min")
        #expect(category.actions.allSatisfy { !$0.options.contains(.foreground) && !$0.options.contains(.authenticationRequired) })
    }

    @Test func doneActionSaysTheRepsAndSnoozeFollowsTheSetting() throws {
        let categories = GTGNotificationContent.categories(repCounts: [5, 1], snoozeMin: 20)
        let five = try #require(categories.first { $0.identifier == "GTG_PROMPT.r5" })
        #expect(five.actions.first?.title == "Done · 5 reps")
        #expect(five.actions[2].title == "Snooze 20 min")
        #expect(categories.first { $0.identifier == "GTG_PROMPT.r1" }?.actions.first?.title == "Done · 1 rep")
        #expect(categories.first { $0.identifier == "GTG_PROMPT.multi" }?.actions.first?.title == "Done (both)")
        #expect(categories.contains { $0.identifier == "GTG_PROMPT" })   // prompts scheduled by older builds
    }

    @Test func singlePromptShowsTodaysProgressAndCarriesPromptAt() throws {
        let fire = GTGTestSupport.utc("2030-10-05T23:00:00Z")
        let today = GTGDaySummary(date: "2030-10-06", sets: 4, reps: 20, skipped: 0)
        let request = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id]), programs: [pull.id: pull], now: fire,
            progress: [pull.id: today]))
        #expect(request.content.body == "Pull-ups × 5 · 4 sets (20 reps) today")
        #expect(request.content.categoryIdentifier == "GTG_PROMPT.r5")
        #expect(GTGNotificationContent.promptAt(from: request.content.userInfo) == fire)
        // No sets yet today: no count.
        let none = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id]), programs: [pull.id: pull], now: fire,
            progress: [pull.id: GTGDaySummary(date: "2030-10-06", sets: 0, reps: 0, skipped: 0)]))
        #expect(none.content.body == "Pull-ups × 5")
    }

    @Test func snoozeKeepsTheProgramsAndThePromptInstant() throws {
        let items = [GTGPromptProgram(programId: pull.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)]
        let prompt = GTGTestSupport.utc("2030-10-05T23:00:00Z")
        let now = prompt.addingTimeInterval(60)
        let request = try #require(GTGNotificationContent.snoozeRequest(programs: items, promptAt: prompt,
                                                                       fireDate: now.addingTimeInterval(900), now: now))
        #expect(request.identifier.hasPrefix("gtgsnooze."))
        #expect(request.content.title == "Grease the groove (snoozed)")
        #expect(GTGNotificationContent.programs(from: request.content.userInfo) == items)
        #expect(GTGNotificationContent.promptAt(from: request.content.userInfo) == prompt)
        #expect((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 900)
    }

    @Test func mergedRequestListsBothProgramsAndRoundTripsUserInfo() throws {
        let fire = GTGTestSupport.utc("2030-10-05T23:00:00Z")
        let request = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id, push.id]),
            programs: [pull.id: pull, push.id: push], now: fire))
        #expect(request.identifier == "gtg.\(Int(fire.timeIntervalSince1970))")
        #expect(request.content.categoryIdentifier == "GTG_PROMPT.multi")
        #expect(request.content.threadIdentifier == "gtg")
        #expect(request.content.interruptionLevel == .active)
        #expect(request.content.body == "Pull-ups × 5 · Push-ups × 8")
        let items = try #require(GTGNotificationContent.programs(from: request.content.userInfo))
        #expect(items.map(\.programId) == [pull.id, push.id])
        #expect(items.map(\.reps) == [5, 8])
    }

    @Test func requestIsNilWhenNoProgramsResolve() {
        let prompt = GTGPrompt(fireDate: .now, programIDs: [UUID()])
        #expect(GTGNotificationContent.request(for: prompt, programs: [:], now: .now) == nil)
    }

    /// Prompts fire by elapsed time: a calendar trigger for the second 02:30 of a fall-back night fired at the first.
    @Test(arguments: [
        "2030-10-05T16:00:00Z", // 03:00 AEDT right after spring-forward (Sun 6 Oct 2030)
        "2030-04-06T15:00:00Z", // first 02:00 on fall-back day (Sun 7 Apr 2030)
        "2030-04-06T16:30:00Z", // the second 02:30 on fall-back day
        "2030-10-05T22:00:00Z", // 09:00 AEDT
    ])
    func triggerFiresAtTheScheduledInstant(iso: String) throws {
        let fire = GTGTestSupport.utc(iso)
        let now = fire.addingTimeInterval(-5400)
        let request = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id]), programs: [pull.id: pull], now: now))
        let trigger = try #require(request.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(trigger.repeats == false)
        #expect(trigger.timeInterval == 5400)
        #expect(GTGNotificationContent.trigger(at: now, now: now).timeInterval == 1)
    }

    @Test func retryRequestKeepsProgramsAndUsesRetryPrefix() throws {
        let items = [GTGPromptProgram(programId: pull.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)]
        let request = try #require(GTGNotificationContent.retryRequest(programs: items, badText: "abc"))
        #expect(request.identifier.hasPrefix("gtgretry."))
        #expect(request.content.body.contains("abc"))
        #expect(GTGNotificationContent.programs(from: request.content.userInfo) == items)
    }
}
