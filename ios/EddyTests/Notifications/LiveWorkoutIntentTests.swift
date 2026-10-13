import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct LiveWorkoutIntentTests {
    /// Finding: after a cold background launch for a lock-screen button the permission snapshot was still the
    /// default (no Time Sensitive) until a view refreshed it, so the rest-over alert lost Time Sensitive.
    @Test func anIntentReadsThePermissionsBeforeSchedulingTheRest() async {
        let center = FakeGTGCenter()
        center.timeSensitive = true
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        #expect(app.restAlertConfig().timeSensitive == false)

        await app.toggleRestPause(workoutId: UUID().uuidString)

        #expect(app.restAlertConfig().timeSensitive == true)
    }

    /// Finding: "Start" on a reminder for tomorrow (or a day-before reminder's snooze) started tomorrow's plan now.
    @Test func startFromAReminderOnlyStartsTodaysPlan() async throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        #expect(app.activeSession == nil)
        let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal"}]}]}]}"#.utf8)
        let today = DayKey.string(.now, timeZone: app.timeZone)
        let plan = PlannedWorkout(date: TodayPlanner.addDays(today, 1), name: "Pull", docData: doc)
        app.context.insert(plan)
        try app.context.save()

        await app.startPlanFromReminder([plan.id], isVariantGroup: false)

        #expect(app.activeSession == nil)
        #expect(plan.statusValue == .planned)
        #expect(app.pendingRoute == .today)
    }

    // MARK: The rest's tick

    /// A superset of lateral raises and curls, two rounds, 60 s rest after the curls (the round's last exercise).
    func supersetApp() throws -> (AppModel, WorkoutSession) {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        let sets = [TemplateSet(repsMin: 10, repsMax: 15, weightKg: 12), TemplateSet(repsMin: 10, repsMax: 15, weightKg: 12)]
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "side-lateral-raise", superset: "A", restS: 60, sets: sets),
            TemplateItem(exerciseId: "dumbbell-bicep-curl", superset: "A", restS: 60, sets: sets),
        ])])
        try app.startPlannedWorkout(name: "Gym day 3", template: doc, plannedWorkoutId: UUID(), equipmentProfileId: nil)
        return (app, try #require(app.activeSession))
    }

    /// Bug (13 Oct): a superset's rest hit 0:00 on the lock screen and stayed there. iOS marks the activity stale (Go)
    /// well after the rest ends and the app is asleep, so the rest's own tick is what gets tapped: once that rest is
    /// over it logs the next set, as Go's tick would, instead of ending a rest that has already ended.
    @Test func theRestTickLogsTheNextSetOnceTheRestIsOver() async throws {
        let (app, session) = try supersetApp()
        let raises = session.sets(for: session.exercises[0])
        let curls = session.sets(for: session.exercises[1])
        let workoutId = session.workout.id.wireString
        await app.completeSet(workoutId: workoutId, setId: raises[0].id.wireString)
        #expect(!app.restTimer.isActive)   // mid-superset: straight on to the curls
        await app.completeSet(workoutId: workoutId, setId: curls[0].id.wireString)
        #expect(app.restTimer.isActive)

        // The rest names the next round's first set, and its tick carries it.
        let resting = app.workoutActivityState(for: session)
        #expect(resting.phase == .resting)
        #expect(resting.exerciseName == "side-lateral-raise")
        #expect(resting.setLabel == "Set 2/2")
        let end = try #require(resting.restEndsAt)
        #expect(WorkoutActivityNow.make(resting, isStale: false, now: .now).tick
                == .endRest(nextSetId: raises[1].id.wireString, restEndsAt: end))

        // The rest ran out 10 s ago while the app slept; the lock screen still shows it at 0:00.
        let ended = Date.now.addingTimeInterval(-10)
        app.restTimer.start(seconds: 60, detail: "", from: ended.addingTimeInterval(-60))
        await app.endRest(workoutId: workoutId, nextSetId: raises[1].id.wireString, restEndsAt: ended)

        #expect(raises[1].isCompleted)
        let next = app.workoutActivityState(for: session)
        #expect(next.exerciseName == "dumbbell-bicep-curl")
        #expect(next.setLabel == "Set 2/2")
        #expect(next.phase == .ready)
    }

    /// While the rest runs (or within a moment of its end, when the tap was meant for the running rest) the tick
    /// only ends the rest.
    @Test func theRestTickOnlyEndsARestThatIsStillOn() async throws {
        let (app, session) = try supersetApp()
        let raises = session.sets(for: session.exercises[0])
        let curls = session.sets(for: session.exercises[1])
        let workoutId = session.workout.id.wireString
        await app.completeSet(workoutId: workoutId, setId: raises[0].id.wireString)
        await app.completeSet(workoutId: workoutId, setId: curls[0].id.wireString)
        let end = try #require(app.restTimer.state.endsAt)

        await app.endRest(workoutId: workoutId, nextSetId: raises[1].id.wireString, restEndsAt: end)
        #expect(!app.restTimer.isActive)
        #expect(!raises[1].isCompleted)

        let justEnded = Date.now.addingTimeInterval(-1)
        app.restTimer.start(seconds: 60, detail: "", from: justEnded.addingTimeInterval(-60))
        await app.endRest(workoutId: workoutId, nextSetId: raises[1].id.wireString, restEndsAt: justEnded)
        #expect(!raises[1].isCompleted)
    }

    // "Skip today" pushing the skip: `BackgroundWorkTests.aReminderSkipReturnsBeforeTheNetworkAndPushesUnderAnAssertion`
    // (the push now runs after the action returns, under a background-task assertion).

    /// Finding: after a cold launch only the ticked exercise had its "Last:" line; the next set is often another one.
    @Test func resumingLoadsLastTimeForEveryExercise() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: FakeGTGCenter())
        let context = app.context
        let start = Date.now.addingTimeInterval(-7 * 86_400)
        let last = Workout(name: "Push", startedAt: start, endedAt: start.addingTimeInterval(3600))
        context.insert(last)
        for (i, id) in ["bench", "ohp"].enumerated() {
            let wex = WorkoutExercise(workoutId: last.id, exerciseId: id, sort: i)
            context.insert(wex)
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: 0, weightKg: 60, reps: 8, completedAt: start))
        }
        let live = Workout(name: "Push", startedAt: .now)
        context.insert(live)
        for (i, id) in ["bench", "ohp"].enumerated() {
            let wex = WorkoutExercise(workoutId: live.id, exerciseId: id, sort: i)
            context.insert(wex)
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: 0))
        }
        try context.save()

        app.resumeLiveWorkout(WorkoutSession(workout: live, context: context))

        #expect(app.activityPrevious["bench"]?.map(\.weightKg) == [60])
        #expect(app.activityPrevious["ohp"]?.map(\.weightKg) == [60])
    }
}
