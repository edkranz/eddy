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

    /// `-eddy-demo-data` (screenshots) colours the whole body map: all 22 muscles, spread across the ramp.
    @Test func demoTrainingStateCoversEveryMuscle() throws {
        let state = try TrainingState.decode(UITestSeeder.trainingStateJSON(demo: true))
        #expect(state.muscles.count == 22)
        #expect(Set(state.muscles.map(\.id)) == Set(BodyMapArtworkTests.canonical))
        #expect(state.muscles.contains { $0.recoveryPct < 60 })
        #expect(state.muscles.contains { $0.recoveryPct >= 60 && $0.recoveryPct < 90 })
        #expect(state.muscles.contains { $0.recoveryPct >= 90 })
    }

    @Test func startFinishAndCloseWorkout() throws {
        let app = AppModel(uiTesting: true)
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        app.startEmptyWorkout()                                  // shows the running one instead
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

    /// ⌄ hides the live workout behind the resume bar; the session, its sets and the rest keep running. Starting a
    /// workout or the rest-over notification's route brings it back.
    @Test func aMinimisedWorkoutKeepsRunningAndComesBack() throws {
        let app = AppModel(uiTesting: true)
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        #expect(app.showsLiveWorkout && !app.isWorkoutMinimised)

        app.restTimer.start(seconds: 90, detail: "")
        app.minimiseWorkout()
        #expect(app.isWorkoutMinimised && !app.showsLiveWorkout)
        #expect(app.activeSession === session)
        #expect(app.restTimer.isActive)

        app.presentWorkout()
        #expect(app.showsLiveWorkout && !app.isWorkoutMinimised)

        app.minimiseWorkout()
        app.startWorkout(routine: routine)                      // a second start shows the running workout
        #expect(app.activeSession === session)
        #expect(app.showsLiveWorkout)

        app.minimiseWorkout()
        app.startEmptyWorkout()
        #expect(app.activeSession === session && app.showsLiveWorkout)
    }

    @Test func aNewWorkoutIsNeverStartedMinimised() throws {
        let app = AppModel(uiTesting: true)
        app.startEmptyWorkout()
        app.minimiseWorkout()
        app.discardActiveWorkout()
        #expect(!app.isWorkoutMinimised && !app.showsLiveWorkout)
        app.startEmptyWorkout()
        #expect(app.showsLiveWorkout && !app.isWorkoutMinimised)
    }

    @Test func minimisingSavesTypingThatWaitsForItsSave() throws {
        let app = AppModel(uiTesting: true)
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        let set = try #require(session.exercises.first.flatMap { session.sets(for: $0).first })
        session.stage(set) { $0.reps = 7 }
        #expect(session.hasPendingEdits)
        app.minimiseWorkout()
        #expect(!session.hasPendingEdits)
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

    /// v1.1: a pick made on Today (or by Claude) for today's local date wins over the weekday rule; a stale pick,
    /// or one naming a deleted profile, falls back to it (same rule as the engine's equipment_profile_today).
    @Test func todaysPickedProfileWinsForItsDateOnly() throws {
        let app = AppModel(uiTesting: true)
        let gym = EquipmentProfile(name: "Gym", equipment: ["barbell"], defaultWeekdays: [1, 2, 3, 4, 5])
        let home = EquipmentProfile(name: "Home", equipment: ["dumbbell"], defaultWeekdays: [6, 7], sort: 1)
        app.context.insert(gym)
        app.context.insert(home)
        let settings = try #require(app.settings)
        settings.todayProfileDate = "2026-09-30"
        settings.todayProfileId = home.id.wireString
        try app.context.save()
        let wednesday = ISO8601.date(from: "2026-09-30T00:00:00.000Z")!    // 10:00 Wednesday in Sydney
        let thursday = ISO8601.date(from: "2026-10-01T00:00:00.000Z")!
        #expect(app.todaysProfileId(now: wednesday) == home.id)
        #expect(app.todaysProfileId(now: thursday) == gym.id)
        home.markDeleted()
        #expect(app.todaysProfileId(now: wednesday) == gym.id)
    }

    @Test func pickingTodaysProfileWritesTheSyncedSetting() throws {
        let app = AppModel(uiTesting: true)
        let home = EquipmentProfile(name: "Home", equipment: ["dumbbell"], defaultWeekdays: [])
        app.context.insert(home)
        try app.context.save()
        let wednesday = ISO8601.date(from: "2026-09-30T00:00:00.000Z")!
        app.pickTodaysProfile(home.id, now: wednesday)
        let settings = try #require(app.settings)
        #expect(settings.needsSync)
        #expect(settings.toRow()["today_profile"] == .object([
            "date": .string("2026-09-30"), "profile_id": .string(home.id.wireString),
        ]))
        #expect(app.todaysProfileId(now: wednesday) == home.id)
        app.pickTodaysProfile(nil, now: wednesday)
        #expect(settings.toRow()["today_profile"] == .null)
    }
}
