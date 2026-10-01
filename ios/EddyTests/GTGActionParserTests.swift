import Foundation
import Testing
@testable import Eddy

@Suite struct GTGActionParserTests {
    let pull = GTGPromptProgram(programId: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", reps: 5)
    let push = GTGPromptProgram(programId: UUID(), exerciseId: "pushups", exerciseName: "Push-ups", reps: 8)

    @Test func doneLogsTargetRepsForEveryProgram() {
        let entries = GTGActionParser.entries(for: .done, programs: [pull, push])
        #expect(entries == [
            GTGLogEntry(programId: pull.programId, exerciseId: "pullups", reps: 5, status: .done),
            GTGLogEntry(programId: push.programId, exerciseId: "pushups", reps: 8, status: .done),
        ])
    }

    @Test func skipLogsSkippedWithZeroReps() {
        #expect(GTGActionParser.entries(for: .skip, programs: [pull]) ==
                [GTGLogEntry(programId: pull.programId, exerciseId: "pullups", reps: 0, status: .skipped)])
    }

    @Test func oneNumberAppliesToAllPrograms() {
        let entries = GTGActionParser.entries(for: .otherReps(" 6 "), programs: [pull, push])
        #expect(entries?.map(\.reps) == [6, 6])
    }

    @Test func oneNumberPerProgramInOrder() {
        #expect(GTGActionParser.entries(for: .otherReps("4, 10"), programs: [pull, push])?.map(\.reps) == [4, 10])
        #expect(GTGActionParser.entries(for: .otherReps("4 10"), programs: [pull, push])?.map(\.reps) == [4, 10])
    }

    @Test func zeroMeansSkipped() {
        #expect(GTGActionParser.entries(for: .otherReps("0"), programs: [pull]) ==
                [GTGLogEntry(programId: pull.programId, exerciseId: "pullups", reps: 0, status: .skipped)])
    }

    @Test(arguments: ["", "abc", "5.5", "5,8,3", "999", "   "])
    func unparseableTextLogsNothing(text: String) {
        let programs = text == "5,8,3" ? [pull, push] : [pull]
        #expect(GTGActionParser.entries(for: .otherReps(text), programs: programs) == nil)
    }

    @Test func noProgramsLogsNothing() {
        #expect(GTGActionParser.entries(for: .done, programs: []) == nil)
    }

    /// Watch dictation can produce words ("six") instead of digits.
    @Test func dictatedNumberWordsAreAccepted() {
        #expect(GTGActionParser.entries(for: .otherReps("Six"), programs: [pull])?.map(\.reps) == [6])
        #expect(GTGActionParser.entries(for: .otherReps("five and eight"), programs: [pull, push])?.map(\.reps) == [5, 8])
        #expect(GTGActionParser.entries(for: .otherReps("twelve."), programs: [pull])?.map(\.reps) == [12])
        #expect(GTGActionParser.entries(for: .otherReps("zero"), programs: [pull])?.map(\.status) == [.skipped])
        #expect(GTGActionParser.entries(for: .otherReps("sixish"), programs: [pull]) == nil)
    }
}
