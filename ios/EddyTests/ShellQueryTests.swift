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

    /// perf: Today, Fuel and Settings read only the newest weigh-in, so their query loads one row.
    @Test func theLatestWeightIsOneRow() throws {
        let context = try makeContext()
        for i in 0..<30 {
            context.insert(BodyMeasurement(kind: "weight", value: 80 + Double(i) / 10, unit: "kg",
                                           at: t0.addingTimeInterval(Double(i) * 86_400)))
        }
        context.insert(BodyMeasurement(kind: "waist", value: 82, unit: "cm", at: t0.addingTimeInterval(99 * 86_400)))
        let deleted = BodyMeasurement(kind: "weight", value: 99, unit: "kg", at: t0.addingTimeInterval(98 * 86_400))
        deleted.deletedAt = t0
        context.insert(deleted)
        try context.save()
        let rows = try context.fetch(BodyMeasurement.latestWeight)
        #expect(rows.count == 1)
        #expect(abs((rows.first?.value ?? 0) - 82.9) < 1e-9)
    }
}
