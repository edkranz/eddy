import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct GTGHoldMenuTests {
    @Test func customRepsAcceptsWholeNumbersInRange() {
        #expect(GTGTodayCard.customReps("7") == 7)
        #expect(GTGTodayCard.customReps(" 12 ") == 12)
        #expect(GTGTodayCard.customReps("200") == 200)
        #expect(GTGTodayCard.customReps("0") == nil)
        #expect(GTGTodayCard.customReps("201") == nil)
        #expect(GTGTodayCard.customReps("abc") == nil)
        #expect(GTGTodayCard.customReps("") == nil)
    }

    @Test func removingTheLastSetTombstonesOnlyTheNewestOfToday() throws {
        let container = try GTGTestSupport.container()
        let context = ModelContext(container)
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        context.insert(program)
        let now = Date.now
        let older = GTGSet(programId: program.id, exerciseId: "pullups", reps: 5, status: .done,
                           at: now.addingTimeInterval(-120))
        let newest = GTGSet(programId: program.id, exerciseId: "pullups", reps: 8, status: .done, at: now)
        context.insert(older)
        context.insert(newest)
        try context.save()

        // The selection AppModel.removeLastGTGSet makes: the newest live set today.
        let start = Calendar.current.startOfDay(for: now)
        let pid = program.id
        var descriptor = FetchDescriptor<GTGSet>(
            predicate: #Predicate { $0.programId == pid && $0.deletedAt == nil && $0.at >= start },
            sortBy: [SortDescriptor(\GTGSet.at, order: .reverse)])
        descriptor.fetchLimit = 1
        let last = try #require(try context.fetch(descriptor).first)
        last.markDeleted()
        try context.save()

        #expect(last.id == newest.id)
        #expect(newest.deletedAt != nil)
        #expect(newest.needsSync == true)
        #expect(older.deletedAt == nil)
    }
}
