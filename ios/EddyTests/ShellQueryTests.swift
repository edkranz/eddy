import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ShellQueryTests {
    @Test func todayShowsFiveMostRecentFinishedWorkouts() throws {
        let context = try makeContext()
        for i in 0..<7 {
            context.insert(Workout(name: "W\(i)", startedAt: t0.addingTimeInterval(Double(i) * 3600),
                                   endedAt: t0.addingTimeInterval(Double(i) * 3600 + 60)))
        }
        context.insert(Workout(name: "Live", startedAt: t0.addingTimeInterval(99_999)))
        let deleted = Workout(name: "Deleted", startedAt: t0.addingTimeInterval(88_888), endedAt: t0.addingTimeInterval(88_900))
        deleted.deletedAt = t0
        context.insert(deleted)
        try context.save()
        #expect(try context.fetch(TodayQueries.recent).map(\.name) == ["W6", "W5", "W4", "W3", "W2"])
    }
}
