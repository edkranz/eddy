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

    @Test func categoryHasDoneSkipAndTextInput() throws {
        let category = GTGNotificationContent.category()
        #expect(category.identifier == "GTG_PROMPT")
        #expect(category.actions.map(\.identifier) == ["GTG_DONE", "GTG_SKIP", "GTG_OTHER"])
        let other = try #require(category.actions.last as? UNTextInputNotificationAction)
        #expect(other.title == "Other reps…")
        #expect(category.actions.allSatisfy { !$0.options.contains(.foreground) && !$0.options.contains(.authenticationRequired) })
    }

    @Test func mergedRequestListsBothProgramsAndRoundTripsUserInfo() throws {
        let fire = GTGTestSupport.utc("2030-10-05T23:00:00Z")
        let request = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id, push.id]),
            programs: [pull.id: pull, push.id: push], timeZone: tz))
        #expect(request.identifier == "gtg.\(Int(fire.timeIntervalSince1970))")
        #expect(request.content.categoryIdentifier == "GTG_PROMPT")
        #expect(request.content.threadIdentifier == "gtg")
        #expect(request.content.interruptionLevel == .active)
        #expect(request.content.body == "Pull-ups × 5 · Push-ups × 8")
        let items = try #require(GTGNotificationContent.programs(from: request.content.userInfo))
        #expect(items.map(\.programId) == [pull.id, push.id])
        #expect(items.map(\.reps) == [5, 8])
    }

    @Test func requestIsNilWhenNoProgramsResolve() {
        let prompt = GTGPrompt(fireDate: .now, programIDs: [UUID()])
        #expect(GTGNotificationContent.request(for: prompt, programs: [:], timeZone: tz) == nil)
    }

    @Test(arguments: [
        "2030-10-05T16:00:00Z", // 03:00 AEDT right after spring-forward (Sun 6 Oct 2030)
        "2030-04-06T15:00:00Z", // first 02:00 on fall-back day (Sun 7 Apr 2030)
        "2030-10-05T22:00:00Z", // 09:00 AEDT
    ])
    func calendarTriggerFiresAtTheScheduledInstant(iso: String) throws {
        let fire = GTGTestSupport.utc(iso)
        let request = try #require(GTGNotificationContent.request(
            for: GTGPrompt(fireDate: fire, programIDs: [pull.id]), programs: [pull.id: pull], timeZone: tz))
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.repeats == false)
        #expect(trigger.nextTriggerDate() == fire)
    }

    @Test func retryRequestKeepsProgramsAndUsesRetryPrefix() throws {
        let items = [GTGPromptProgram(programId: pull.id, exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)]
        let request = try #require(GTGNotificationContent.retryRequest(programs: items, badText: "abc"))
        #expect(request.identifier.hasPrefix("gtgretry."))
        #expect(request.content.body.contains("abc"))
        #expect(GTGNotificationContent.programs(from: request.content.userInfo) == items)
    }
}
