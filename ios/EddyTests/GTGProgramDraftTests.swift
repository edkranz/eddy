import Foundation
import Testing
@testable import Eddy

@Suite struct GTGProgramDraftTests {
    func valid() -> GTGProgramDraft {
        var draft = GTGProgramDraft()
        draft.exerciseId = "pullups"
        return draft
    }

    @Test func defaultsAreHourly9To5Weekdays() {
        let draft = GTGProgramDraft()
        #expect(draft.windowStartMinutes == 540)
        #expect(draft.windowEndMinutes == 1020)
        #expect(draft.intervalMin == 60)
        #expect(draft.weekdays == [1, 2, 3, 4, 5])
        #expect(draft.validationMessage == "Choose an exercise.")
        #expect(valid().validationMessage == nil)
        #expect(valid().promptsPerDay == 9)
    }

    @Test func rejectsWindowsThatCrossMidnightOrAreEmpty() {
        var draft = valid()
        draft.windowStartMinutes = 22 * 60
        draft.windowEndMinutes = 60
        #expect(draft.validationMessage?.contains("midnight") == true)
        draft.windowEndMinutes = 22 * 60
        #expect(draft.validationMessage?.contains("midnight") == true)
        #expect(draft.promptsPerDay == 0)
    }

    @Test func rejectsBadRepsIntervalAndDays() {
        var draft = valid()
        draft.repsPerSet = 0
        #expect(draft.validationMessage == "Reps per set must be 1–100.")
        draft = valid()
        draft.intervalMin = 10
        #expect(draft.validationMessage == "Interval must be 15–480 minutes.")
        draft = valid()
        draft.weekdays = []
        #expect(draft.validationMessage == "Pick at least one day.")
    }

    @Test func warnsWhenPromptsExceedTheRollingCapacity() {
        var draft = valid()
        draft.intervalMin = 15
        draft.windowStartMinutes = 6 * 60
        draft.windowEndMinutes = 22 * 60
        #expect(draft.promptsPerDay == 65)
        #expect(draft.capacityWarning != nil)
        #expect(valid().capacityWarning == nil)
    }

    @Test func roundTripsThroughAProgram() throws {
        var draft = valid()
        draft.repsPerSet = 6
        draft.windowStartMinutes = 8 * 60 + 30
        draft.weekdays = [6, 7]
        let program = try #require(draft.makeProgram())
        #expect(program.windowStart == "08:30")
        #expect(program.weekdays == [6, 7])
        #expect(program.needsSync == true)
        #expect(GTGProgramDraft(program: program) == draft)

        var edit = GTGProgramDraft(program: program)
        edit.active = false
        let before = program.updatedAt
        edit.apply(to: program)
        #expect(program.active == false)
        #expect(program.updatedAt >= before)
    }

    @Test func invalidDraftMakesNoProgram() {
        #expect(GTGProgramDraft().makeProgram() == nil)
    }
}
