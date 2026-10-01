import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct AppShellTests {
    @Test func uiTestingModeIsSignedInSeededAndOffline() throws {
        let app = AppModel(uiTesting: true)
        #expect(app.auth.userId == UITestSeeder.userId)
        #expect(app.syncEngine == nil)
        let routines = try app.context.fetch(FetchDescriptor<Routine>())
        #expect(routines.map(\.name) == [UITestSeeder.routineName])
        #expect(try Workout.recentFinished(limit: 5, in: app.context).count == 1)
        #expect(app.settings?.defaultRestS == 90)
    }

    /// UI-test mode never calls the network: the heatmap card's refresh is served a seeded state.
    @Test func uiTestingTrainingStateIsSeededNotFetched() async throws {
        let app = AppModel(uiTesting: true)
        await app.trainingState.refresh()
        #expect(app.trainingState.lastError == nil)
        let state = try #require(app.trainingState.state)
        #expect(state.muscles.map(\.id) == ["chest", "triceps"])
        #expect(state.muscles.first?.readyAt != nil)
    }

    @Test func startFinishAndCloseWorkout() throws {
        let app = AppModel(uiTesting: true)
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        app.startEmptyWorkout()                                  // ignored while one is running
        #expect(app.activeSession === session)
        let wex = try #require(session.exercises.first)
        let set = try #require(session.sets(for: wex).first)
        try session.update(set) { $0.weightKg = 62.5; $0.reps = 8 }
        try session.complete(set)
        let summary = try #require(app.finishActiveWorkout())
        #expect(summary.completedSets == 1)
        #expect(summary.prs.map(\.exerciseId) == [UITestSeeder.benchId])
        app.closeFinishedWorkout()
        #expect(app.activeSession == nil)
        #expect(try Workout.recentFinished(limit: 5, in: app.context).first?.name == UITestSeeder.routineName)
    }

    @Test func wipeRemovesUserDataButKeepsReference() throws {
        let app = AppModel(uiTesting: true)
        app.context.insert(Exercise(id: "custom", userId: UITestSeeder.userId.wireString, name: "Mine"))
        try app.context.save()
        try LocalStore.wipeUserData(app.context)
        #expect(try app.context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try app.context.fetch(FetchDescriptor<Routine>()).isEmpty)
        #expect(try Exercise.find(id: "custom", in: app.context) == nil)
        #expect(try Exercise.find(id: UITestSeeder.benchId, in: app.context) != nil)
    }

    @Test func todaysProfileFollowsWeekday() throws {
        let app = AppModel(uiTesting: true)
        let gym = EquipmentProfile(name: "Gym", equipment: ["barbell"], defaultWeekdays: [1, 2, 3, 4, 5])
        let home = EquipmentProfile(name: "Home", equipment: ["dumbbell"], defaultWeekdays: [6, 7], sort: 1)
        app.context.insert(gym)
        app.context.insert(home)
        try app.context.save()
        let wednesday = ISO8601.date(from: "2026-09-30T00:00:00.000Z")!    // 10:00 Wednesday in Sydney
        let saturday = ISO8601.date(from: "2026-10-03T00:00:00.000Z")!
        #expect(app.todaysProfileId(now: wednesday) == gym.id)
        #expect(app.todaysProfileId(now: saturday) == home.id)
    }
}
