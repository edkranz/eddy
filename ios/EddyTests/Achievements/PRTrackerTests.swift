import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// The tracker's environment, switchable mid-test.
@MainActor
final class PRTestEnvironment {
    var enabled = true
    var active = true
    var canNotify = true
    var celebrated: [PRToast] = []

    func install(on tracker: PRTracker) {
        tracker.environment = PRTrackerEnvironment(
            isEnabled: { [unowned self] in enabled },
            isAppActive: { [unowned self] in active },
            canNotify: { [unowned self] in canNotify },
            eddySound: { true },
            formatter: { UnitFormatter(system: .metric) },
            celebrate: { [unowned self] in celebrated.append($0) })
    }
}

@MainActor
@Suite struct PRTrackerTests {
    let container: ModelContainer
    let context: ModelContext
    let center = FakeGTGCenter()
    let env = PRTestEnvironment()
    let tracker: PRTracker
    let lastWeek = Date(timeIntervalSince1970: 1_790_000_000)

    init() throws {
        container = try EddySchema.makeContainer(inMemory: true)
        TestContainers.keep(container)
        context = container.mainContext
        tracker = PRTracker(container: container, center: center)
        env.install(on: tracker)
        context.insert(Exercise(id: "bench", name: "Bench Press", source: "curated", trackingType: .weightReps))
        context.insert(Exercise(id: "row", name: "Row", source: "curated", trackingType: .weightReps))
        context.insert(Exercise(id: "pushup", name: "Push-up", source: "curated", trackingType: .bodyweightReps, bwFactor: 0.64))
        // Last week: bench 3 × 100 kg × 5, push-ups 15 + 12.
        let past = Workout(name: "Push", startedAt: lastWeek, endedAt: lastWeek.addingTimeInterval(3600))
        context.insert(past)
        let bench = WorkoutExercise(workoutId: past.id, exerciseId: "bench", sort: 0)
        let pushups = WorkoutExercise(workoutId: past.id, exerciseId: "pushup", sort: 1)
        context.insert(bench)
        context.insert(pushups)
        for i in 0..<3 {
            context.insert(WorkoutSet(workoutExerciseId: bench.id, sort: i, weightKg: 100, reps: 5, rir: 2, completedAt: lastWeek))
        }
        for (i, reps) in [15, 12].enumerated() {
            context.insert(WorkoutSet(workoutExerciseId: pushups.id, sort: i, reps: reps, completedAt: lastWeek))
        }
        try context.save()
    }

    /// A live workout with `exerciseId` and its first set, hooked to the tracker like `AppModel.attachAchievements`.
    private func start(_ exerciseIds: [String] = ["bench"]) throws -> WorkoutSession {
        let session = try WorkoutSession.startEmpty(in: context)
        for id in exerciseIds { try session.addExercise(id, restS: 0) }
        tracker.begin(session)
        session.onSetCompletionChanged = { [tracker, weak session] set in
            if let session { tracker.setCompletionChanged(set, in: session) }
        }
        return session
    }

    private func set(_ session: WorkoutSession, exercise: Int = 0, _ index: Int) throws -> WorkoutSet {
        let wex = session.exercises[exercise]
        while session.sets(for: wex).count <= index { try session.addSet(to: wex) }
        return session.sets(for: wex)[index]
    }

    private func tick(_ set: WorkoutSet, in session: WorkoutSession, kg: Double? = nil, reps: Int? = nil,
                      type: SetType = .normal) async throws {
        try session.update(set) {
            $0.weightKg = kg
            $0.reps = reps
            $0.rir = 2
            $0.type = type.rawValue
        }
        try session.complete(set)
        await tracker.settle()
    }

    private func untick(_ set: WorkoutSet, in session: WorkoutSession) async throws {
        try session.uncomplete(set)
        await tracker.settle()
    }

    // MARK: Toasts

    @Test func aRecordSetShowsOneToastWithTheOthersListed() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)

        let toast = try #require(tracker.toast)
        #expect(toast.exerciseName == "Bench Press")
        #expect(toast.setText == "105 kg × 5")
        #expect(toast.headline == "Heaviest weight")
        #expect(toast.details == ["e1RM 129.5 kg", "Set volume 525 kg"])
        #expect(env.celebrated == [toast])
        #expect(center.pending.isEmpty)
    }

    @Test func anOrdinarySetShowsNothing() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 100, reps: 5)
        #expect(tracker.toast == nil)
        #expect(env.celebrated.isEmpty)
    }

    @Test func warmUpsAreNeverCelebrated() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 140, reps: 5, type: .warmup)
        #expect(tracker.toast == nil)
    }

    @Test func aFirstTimeExerciseIsQuiet() async throws {
        let session = try start(["row"])
        try await tick(try set(session, 0), in: session, kg: 200, reps: 10)
        #expect(tracker.toast == nil)
        #expect(env.celebrated.isEmpty)
    }

    @Test func untickRetractsSilentlyAndARetickIsNotCelebratedTwice() async throws {
        let session = try start()
        let first = try set(session, 0)
        try await tick(first, in: session, kg: 105, reps: 5)
        #expect(tracker.toast != nil)

        try await untick(first, in: session)
        #expect(tracker.toast == nil)
        #expect(env.celebrated.count == 1)

        try session.complete(first)
        await tracker.settle()
        #expect(tracker.toast == nil)
        #expect(env.celebrated.count == 1)

        // A genuinely better set later is celebrated: one more rep at 105 (not a heavier weight).
        try await tick(try set(session, 1), in: session, kg: 105, reps: 6)
        #expect(tracker.toast?.headline == "e1RM 133 kg")
        #expect(tracker.toast?.details == ["Most reps at 105 kg", "Set volume 630 kg"])
        #expect(env.celebrated.count == 2)
    }

    @Test func aLowerRecordAfterAnUntickIsNotCelebratedAgain() async throws {
        let session = try start()
        let first = try set(session, 0)
        try await tick(first, in: session, kg: 110, reps: 5)
        try await untick(first, in: session)
        // 105 still beats last week, but not the 110 already celebrated today.
        try await tick(try set(session, 1), in: session, kg: 105, reps: 5)
        #expect(env.celebrated.count == 1)
    }

    @Test func toastsQueueAndADismissShowsTheNext() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)
        try await tick(try set(session, 1), in: session, kg: 110, reps: 5)
        let first = try #require(tracker.toast)
        #expect(first.setText == "105 kg × 5")
        #expect(env.celebrated.count == 1)

        tracker.dismiss(first.id)
        #expect(tracker.toast?.setText == "110 kg × 5")
        #expect(env.celebrated.count == 2)
        tracker.dismiss(first.id)   // a stale timer does nothing
        #expect(tracker.toast?.setText == "110 kg × 5")
        tracker.dismiss(try #require(tracker.toast).id)
        #expect(tracker.toast == nil)
    }

    @Test func untickingAQueuedSetDropsItsToast() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)
        let second = try set(session, 1)
        try await tick(second, in: session, kg: 110, reps: 5)
        try await untick(second, in: session)
        tracker.dismiss(try #require(tracker.toast).id)
        #expect(tracker.toast == nil)
    }

    @Test func theWorkoutVolumeRecordFiresOnceWhenPassed() async throws {
        let session = try start()
        for i in 0..<3 { try await tick(try set(session, i), in: session, kg: 100, reps: 5) }   // 1500 = last week
        #expect(env.celebrated.isEmpty)
        try await tick(try set(session, 3), in: session, kg: 60, reps: 5)                       // 1800
        #expect(tracker.toast?.headline == "Workout volume 1800 kg")
        tracker.dismiss(try #require(tracker.toast).id)
        try await tick(try set(session, 4), in: session, kg: 60, reps: 5)
        #expect(tracker.toast == nil)
        #expect(env.celebrated.count == 1)
    }

    @Test func bodyweightRepsInAWorkoutFireOnce() async throws {
        let session = try start(["pushup"])
        try await tick(try set(session, 0), in: session, reps: 14)
        try await tick(try set(session, 1), in: session, reps: 12)   // 26 of 27
        #expect(env.celebrated.isEmpty)
        try await tick(try set(session, 2), in: session, reps: 5)    // 31
        #expect(tracker.toast?.headline == "Workout reps 31")
        #expect(tracker.toast?.setText == "BW × 5")
    }

    @Test func turnedOffInSettingsShowsNothing() async throws {
        env.enabled = false
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)
        #expect(tracker.toast == nil)
        #expect(center.pending.isEmpty)
    }

    // MARK: Lock screen

    @Test func aTickFromTheLockScreenPostsANotificationAndAnUntickWithdrawsIt() async throws {
        env.active = false
        let session = try start()
        let first = try set(session, 0)
        try await tick(first, in: session, kg: 105, reps: 5)

        #expect(tracker.toast == nil)
        #expect(env.celebrated.isEmpty)
        let request = try #require(center.pending.first)
        #expect(request.identifier == "eddy.pr.\(first.id.wireString)")
        #expect(request.content.title == "New PR · Bench Press")
        #expect(request.content.body == "105 kg × 5 · Heaviest weight · e1RM 129.5 kg · Set volume 525 kg")
        #expect(request.content.categoryIdentifier.isEmpty)
        #expect(request.trigger == nil)
        #expect(NotificationIdentifiers.isEddy(request.identifier))

        try await untick(first, in: session)
        #expect(center.pending.isEmpty)
    }

    @Test func noNotificationWithoutPermissionOrWithTheMasterSwitchOff() async throws {
        env.active = false
        env.canNotify = false
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)
        #expect(center.pending.isEmpty)
    }

    // MARK: History loads

    @Test func historyLoadsOncePerExercisePerWorkout() async throws {
        let session = try start()
        #expect(tracker.loadCount == 1)
        for i in 0..<4 { try await tick(try set(session, i), in: session, kg: 100 + Double(i), reps: 5) }
        #expect(tracker.loadCount == 1)
        try session.addExercise("row", restS: 0)
        tracker.prepare(session.exercises.map(\.exerciseId))
        #expect(tracker.loadCount == 2)
        try await tick(try set(session, exercise: 1, 0), in: session, kg: 50, reps: 5)
        #expect(tracker.loadCount == 2)

        // Another workout starts afresh.
        let next = try WorkoutSession.startEmpty(in: context)
        tracker.begin(next)
        #expect(tracker.loadCount == 2)   // no exercises yet
        #expect(tracker.toast == nil)
    }

    @Test func endingTheWorkoutClearsTheToast() async throws {
        let session = try start()
        try await tick(try set(session, 0), in: session, kg: 105, reps: 5)
        tracker.end()
        #expect(tracker.toast == nil)
        // A late tick of an ended workout is ignored.
        try await tick(try set(session, 1), in: session, kg: 120, reps: 5)
        #expect(tracker.toast == nil)
    }
}

/// The app wiring: a live workout's ticks reach the tracker.
@MainActor
@Suite struct PRAppWiringTests {
    @Test func aTickInTheLiveWorkoutShowsAToast() async throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        app.achievements.environment.isAppActive = { true }
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first { $0.name == UITestSeeder.routineName })
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        let set = try #require(session.sets(for: session.exercises[0]).first)
        try session.update(set) { $0.weightKg = 62.5; $0.reps = 8 }   // seeded last time: 60 × 8
        try session.complete(set)
        await app.achievements.settle()

        #expect(app.achievements.toast?.headline == "Heaviest weight")
        app.discardActiveWorkout()
        #expect(app.achievements.toast == nil)
    }

    /// Integration (perf's background paths × achievements): a set ticked from the lock screen's Live Activity adds its
    /// PR notification before the intent returns (iOS may suspend the app right after); the push runs on afterwards.
    @Test func aLockScreenTickAddsItsPRNotificationBeforeTheIntentReturns() async throws {
        let center = FakeGTGCenter()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        app.achievements.environment.isAppActive = { false }
        app.achievements.environment.canNotify = { true }
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first { $0.name == UITestSeeder.routineName })
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        let set = try #require(session.sets(for: session.exercises[0]).first)
        try session.update(set) { $0.weightKg = 62.5; $0.reps = 8 }   // seeded last time: 60 × 8

        await app.completeSet(workoutId: session.workout.id.wireString, setId: set.id.uuidString)

        #expect(set.isCompleted)
        #expect(center.pending.map(\.identifier).contains(NotificationIdentifiers.personalRecord + set.id.wireString))
        #expect(app.achievements.toast == nil)
        app.discardActiveWorkout()
    }
}
