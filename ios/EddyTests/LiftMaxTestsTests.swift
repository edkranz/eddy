import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Spec §6 (#16 - Max test reminders): which opted-in lifts are due for a max test, on the device, from synced data.
@MainActor
@Suite struct LiftMaxTestsTests {
    let tz = GTGTestSupport.sydney
    /// Wed 21 Oct 2026, 12:00 AEDT.
    let now = GTGTestSupport.utc("2026-10-21T01:00:00Z")

    struct Fixture {
        let context: ModelContext
        let workout: Workout
    }

    func fixture() throws -> Fixture {
        let context = try GTGTestSupport.container().mainContext
        let workout = Workout(name: "Test day", startedAt: GTGTestSupport.utc("2026-10-01T00:00:00Z"))
        context.insert(workout)
        return Fixture(context: context, workout: workout)
    }

    @discardableResult
    func optIn(_ f: Fixture, _ exerciseId: String, every days: Int?) -> ExerciseSettings {
        let row = ExerciseSettings(exerciseId: exerciseId, maxTestIntervalDays: days)
        f.context.insert(row)
        return row
    }

    @discardableResult
    func test(_ f: Fixture, _ exerciseId: String, at iso: String, type: SetType = .failure, maxTest: Bool = true,
              excluded: Bool = false) -> (WorkoutExercise, WorkoutSet) {
        let wex = WorkoutExercise(workoutId: f.workout.id, exerciseId: exerciseId, sort: 0)
        wex.excludeFromTrends = excluded
        f.context.insert(wex)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, type: type, reps: 5, completedAt: GTGTestSupport.utc(iso))
        set.isMaxTest = maxTest
        f.context.insert(set)
        return (wex, set)
    }

    @Test func dueWhenOptedInAndUntested() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 28)
        let off = optIn(f, "bench", every: nil)
        try f.context.save()

        let due = LiftMaxTests.due(settings: [squat, off], sets: [], now: now, exercises: [], timeZone: tz)

        #expect(due == ["squat"])
    }

    @Test func notDueWithinInterval() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 28)
        // 27 local days ago: still inside the interval.
        let (wex, set) = test(f, "squat", at: "2026-09-24T01:00:00Z")
        try f.context.save()

        #expect(LiftMaxTests.due(settings: [squat], sets: [set], now: now, exercises: [wex], timeZone: tz).isEmpty)
    }

    @Test func dueOnTheIntervalDayCountedInLocalDays() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 28)
        // Tested Wed 23 Sep 23:30 AEST = 13:30Z: 28 local days before Wed 21 Oct, whatever the clock time.
        let (wex, set) = test(f, "squat", at: "2026-09-23T13:30:00Z")
        try f.context.save()

        #expect(LiftMaxTests.due(settings: [squat], sets: [set], now: now, exercises: [wex], timeZone: tz) == ["squat"])
        // The same instant reads as 27 days in a zone behind Sydney by a day, so it is not due there.
        let la = TimeZone(identifier: "America/Los_Angeles")!
        #expect(LiftMaxTests.due(settings: [squat], sets: [set], now: now, exercises: [wex], timeZone: la).isEmpty)
    }

    @Test func onlyTheNewestTestCounts() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 14)
        let (oldWex, old) = test(f, "squat", at: "2026-08-01T01:00:00Z")
        let (newWex, recent) = test(f, "squat", at: "2026-10-15T01:00:00Z")
        try f.context.save()

        #expect(LiftMaxTests.due(settings: [squat], sets: [old, recent], now: now, exercises: [oldWex, newWex], timeZone: tz).isEmpty)
    }

    @Test func thingsThatAreNotATestDoNotCount() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 14)
        let (w1, ordinary) = test(f, "squat", at: "2026-10-20T01:00:00Z", maxTest: false)
        let (w2, warmup) = test(f, "squat", at: "2026-10-20T01:00:00Z", type: .warmup)
        let (w3, left) = test(f, "squat", at: "2026-10-20T01:00:00Z", excluded: true)
        let (w4, deleted) = test(f, "squat", at: "2026-10-20T01:00:00Z")
        deleted.markDeleted()
        let (w5, unticked) = test(f, "squat", at: "2026-10-20T01:00:00Z")
        unticked.completedAt = nil
        let (w6, future) = test(f, "squat", at: "2026-10-22T01:00:00Z")
        try f.context.save()

        let sets = [ordinary, warmup, left, deleted, unticked, future]
        #expect(LiftMaxTests.due(settings: [squat], sets: sets, now: now, exercises: [w1, w2, w3, w4, w5, w6], timeZone: tz) == ["squat"])
    }

    @Test func aSetOfAnotherExerciseOrOfADeletedExerciseRowDoesNotCount() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 14)
        let (otherWex, other) = test(f, "bench", at: "2026-10-20T01:00:00Z")
        let (goneWex, gone) = test(f, "squat", at: "2026-10-20T01:00:00Z")
        goneWex.markDeleted()
        try f.context.save()

        #expect(LiftMaxTests.due(settings: [squat], sets: [other, gone], now: now, exercises: [otherWex, goneWex], timeZone: tz) == ["squat"])
    }

    @Test func aDeletedSettingsRowIsNotOptedIn() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 14)
        squat.deletedAt = now
        try f.context.save()

        #expect(LiftMaxTests.due(settings: [squat], sets: [], now: now, exercises: [], timeZone: tz).isEmpty)
    }

    @Test func dueIdsComeBackSortedByExercise() throws {
        let f = try fixture()
        let rows = ["squat", "bench", "deadlift"].map { optIn(f, $0, every: 14) }
        try f.context.save()

        #expect(LiftMaxTests.due(settings: rows, sets: [], now: now, exercises: [], timeZone: tz) == ["bench", "deadlift", "squat"])
    }

    /// The store lookup behind Today and the weekend reminder: it skips sets of a deleted workout.
    @Test func theStoreLookupIgnoresTestsInADeletedWorkout() throws {
        let f = try fixture()
        optIn(f, "squat", every: 14)
        optIn(f, "bench", every: 14)
        test(f, "squat", at: "2026-10-20T01:00:00Z")
        test(f, "bench", at: "2026-10-20T01:00:00Z")
        try f.context.save()
        #expect(LiftMaxTests.due(in: f.context, now: now, timeZone: tz) == [])

        f.workout.markDeleted()
        try f.context.save()
        #expect(LiftMaxTests.due(in: f.context, now: now, timeZone: tz) == ["bench", "squat"])
    }

    /// Due as of a later day (the Saturday reminder), counting only tests completed before now.
    @Test func dueAsOfALaterDayCountsOnlyTestsDoneByNow() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 28)
        // Tested Sat 26 Sep: 25 days before now, 28 days before Sat 24 Oct.
        let (wex, set) = test(f, "squat", at: "2026-09-26T01:00:00Z")
        // A test dated after now (clock skew, or a planned one) is no test.
        let (futureWex, future) = test(f, "squat", at: "2026-10-23T01:00:00Z")
        try f.context.save()
        let saturday = GTGTestSupport.utc("2026-10-23T22:00:00Z")

        #expect(LiftMaxTests.due(settings: [squat], sets: [set], now: saturday, exercises: [wex], timeZone: tz,
                                 testsUntil: now) == ["squat"])
        #expect(LiftMaxTests.due(settings: [squat], sets: [set], now: now, exercises: [wex], timeZone: tz).isEmpty)
        #expect(LiftMaxTests.due(settings: [squat], sets: [set, future], now: saturday, exercises: [wex, futureWex],
                                 timeZone: tz, testsUntil: now) == ["squat"])
    }

    /// The views that watch max tests (Today's section, the notification lifecycle) fetch only completed max-test sets
    /// from the last 60 days: an older test can't change whether a lift is due (the longest interval is 56 days).
    @Test func theWatchedSetsAreRecentCompletedMaxTests() throws {
        let f = try fixture()
        let (_, recent) = test(f, "squat", at: "2026-10-01T01:00:00Z")
        test(f, "squat", at: "2026-08-01T01:00:00Z")                       // 81 days back
        test(f, "squat", at: "2026-10-10T01:00:00Z", maxTest: false)
        let (_, open) = test(f, "bench", at: "2026-10-10T01:00:00Z")
        open.completedAt = nil
        try f.context.save()
        let watched = try f.context.fetch(FetchDescriptor<WorkoutSet>(predicate: LiftMaxTests.watchedSets(now: now)))
        #expect(watched.map(\.id) == [recent.id])
        #expect(LiftMaxTests.watchWindowDays > 56)
    }

    /// Today's section refreshes when an entry is left out of trends (a test that stops counting) or the day changes.
    @Test func theDueSectionKeyFollowsExclusionsAndTheDay() throws {
        let f = try fixture()
        let squat = optIn(f, "squat", every: 14)
        let (wex, set) = test(f, "squat", at: "2026-10-20T01:00:00Z")
        try f.context.save()
        let base = MaxTestDueSection.refreshKey(settings: [squat], sets: [set], excluded: [], day: "2026-10-21")
        #expect(base == MaxTestDueSection.refreshKey(settings: [squat], sets: [set], excluded: [], day: "2026-10-21"))
        wex.excludeFromTrends = true
        #expect(base != MaxTestDueSection.refreshKey(settings: [squat], sets: [set], excluded: [wex], day: "2026-10-21"))
        #expect(base != MaxTestDueSection.refreshKey(settings: [squat], sets: [set], excluded: [], day: "2026-10-22"))
    }
}
