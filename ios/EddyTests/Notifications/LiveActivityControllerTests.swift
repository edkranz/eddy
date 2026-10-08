import ActivityKit
import Foundation
import Testing
@testable import Eddy

/// ActivityKit in memory: `request` starts an active activity, `end` ends it (so it stays listed, like a finished
/// activity waiting for its dismissal policy), and every call is recorded.
@MainActor
final class FakeLiveActivities<Attributes: ActivityAttributes> where Attributes.ContentState: Sendable {
    private(set) var list: [LiveActivityInfo<Attributes>] = []
    private(set) var updates: [(id: String, state: Attributes.ContentState)] = []
    private(set) var ended: [String] = []
    /// The dismissal policy of each `end`, in order.
    private(set) var endPolicies: [ActivityUIDismissalPolicy] = []
    private var counter = 0

    var client: LiveActivityClient<Attributes> {
        LiveActivityClient(
            activities: { [unowned self] in list },
            request: { [unowned self] attributes, content in
                counter += 1
                let id = "activity\(counter)"
                list.append(LiveActivityInfo(id: id, attributes: attributes, state: .active, content: content.state))
                return id
            },
            update: { [unowned self] id, content in updates.append((id, content.state)) },
            end: { [unowned self] id, _, policy in
                ended.append(id)
                endPolicies.append(policy)
                set(id, .ended)
            })
    }

    /// Adds an activity, e.g. one left by an earlier launch.
    func add(_ id: String, _ attributes: Attributes, _ state: Attributes.ContentState, activityState: ActivityState = .active) {
        list.append(LiveActivityInfo(id: id, attributes: attributes, state: activityState, content: state))
    }

    /// iOS changed an activity's state (the user swiped it away, or it ended).
    func set(_ id: String, _ state: ActivityState) {
        list = list.map { $0.id == id ? LiveActivityInfo(id: $0.id, attributes: $0.attributes, state: state, content: $0.content) : $0 }
    }

    func isLive(_ id: String) -> Bool {
        list.first { $0.id == id }?.isLive ?? false
    }
}

@MainActor
@Suite struct GTGDayActivityControllerTests {
    let tz = GTGTestSupport.sydney
    let program = GTGProgramSnapshot(id: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 5,
                                     windowStart: "08:00", windowEnd: "20:00", intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
    let tuesdayTen = GTGTestSupport.utc("2026-10-05T23:00:00Z")    // Tue 6 Oct, 10:00 AEDT
    let wednesdayTen = GTGTestSupport.utc("2026-10-06T23:00:00Z")  // Wed 7 Oct, 10:00 AEDT

    func controller(_ fake: FakeLiveActivities<GTGDayAttributes>) -> GTGDayActivityController {
        let controller = GTGDayActivityController()
        controller.isEnabled = { true }
        controller.client = fake.client
        return controller
    }

    var input: GTGScheduleInput { GTGScheduleInput(programs: [program], timeZone: tz, activeWorkoutStartedAt: nil) }

    /// Finding: on a new day `refresh` ended yesterday's activity with a task that listed the activities only when it
    /// ran, so it also ended the one `refresh` had just started.
    @Test func aNewDaysActivitySurvivesEndingYesterdays() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = controller(fake)
        controller.refresh(input: input, now: tuesdayTen, canStart: true, allowed: true)
        let yesterday = controller.activityId
        #expect(yesterday != nil)

        controller.refresh(input: input, now: wednesdayTen, canStart: true, allowed: true)
        await controller.settled()

        let today = controller.activityId
        #expect(today != nil && today != yesterday)
        #expect(fake.ended == [yesterday].compactMap { $0 })
        #expect(fake.isLive(today ?? ""))
    }

    /// The user swiped the activity away: the controller forgets it and starts a new one next time it may.
    @Test func aDismissedActivityIsStartedAgain() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = controller(fake)
        controller.refresh(input: input, now: tuesdayTen, canStart: true, allowed: true)
        let first = controller.activityId
        fake.set(first ?? "", .dismissed)

        controller.refresh(input: input, now: tuesdayTen.addingTimeInterval(60), canStart: true, allowed: true)
        await controller.settled()

        #expect(controller.activityId != nil && controller.activityId != first)
        #expect(fake.updates.isEmpty)
    }

    @Test func reconcileAdoptsOnlyALiveActivity() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let state = GTGDayActivityController.state(input: input, now: tuesdayTen)
        fake.add("finished", GTGDayAttributes(date: "2026-10-06", timezone: tz.identifier), state, activityState: .ended)
        let controller = controller(fake)

        controller.reconcile(today: "2026-10-06")
        await controller.settled()

        #expect(controller.activityId == nil)
        #expect(fake.ended.isEmpty)
    }

    /// perf H2: a refresh that changes nothing (a reschedule, a second trigger for the same log) sends nothing.
    @Test func anUnchangedStateIsNotSentAgain() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = controller(fake)
        controller.refresh(input: input, now: tuesdayTen, canStart: true, allowed: true)
        controller.refresh(input: input, now: tuesdayTen, canStart: true, allowed: true)
        controller.refresh(input: input, now: tuesdayTen, canStart: false, allowed: true)
        await controller.settled()
        #expect(fake.updates.isEmpty)

        var logged = input
        logged.recentSets = [GTGSetSnapshot(programId: program.id, reps: 5, status: .done, at: tuesdayTen)]
        controller.refresh(input: logged, now: tuesdayTen, canStart: false, allowed: true)
        controller.refresh(input: logged, now: tuesdayTen, canStart: false, allowed: true)
        await controller.settled()
        #expect(fake.updates.map(\.state.programs.first?.setsToday) == [1])
    }

    /// Bug (8 Oct): pull-ups Mon/Wed/Fri and push-ups Tue/Thu showed both counters on a Thursday. The activity shows
    /// what the Today card shows (`GTGStats.dueToday`), never a program that does not run today.
    @Test func showsOnlyTheProgramsThatRunToday() {
        let pullups = GTGProgramSnapshot(id: UUID(), exerciseId: "pullups", exerciseName: "Pull-ups", repsPerSet: 4,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 60, weekdays: [1, 3, 5])
        let pushups = GTGProgramSnapshot(id: UUID(), exerciseId: "pushups", exerciseName: "Push-ups", repsPerSet: 5,
                                         windowStart: "09:00", windowEnd: "17:00", intervalMin: 120, weekdays: [2, 4])
        let thursdayTen = GTGTestSupport.utc("2026-10-07T23:00:00Z")   // Thu 8 Oct, 10:00 AEDT
        let input = GTGScheduleInput(programs: [pullups, pushups], timeZone: tz, activeWorkoutStartedAt: nil)
        let state = GTGDayActivityController.state(input: input, now: thursdayTen)
        #expect(state.programs.map(\.name) == ["Push-ups"])
    }

    /// The only program due today is paused until tomorrow: the Today card hides it, so there is no activity either.
    @Test func noActivityWhenEveryProgramIsPausedForTheRestOfTheDay() async {
        let fake = FakeLiveActivities<GTGDayAttributes>()
        let controller = controller(fake)
        var paused = program
        paused.pausedUntil = GTGTestSupport.utc("2026-10-06T21:00:00Z")   // Wed 7 Oct, 08:00 AEDT
        controller.refresh(input: GTGScheduleInput(programs: [paused], timeZone: tz, activeWorkoutStartedAt: nil),
                           now: tuesdayTen, canStart: true, allowed: true)
        await controller.settled()
        #expect(controller.activityId == nil)
        #expect(fake.list.isEmpty)
    }
}

@MainActor
@Suite struct WorkoutActivityControllerTests {
    let attributes = WorkoutActivityAttributes(workoutId: "w1", workoutName: "Push", startedAt: GTGTestSupport.utc("2026-10-06T23:00:00Z"))

    func state(_ completed: Int, phase: WorkoutActivityAttributes.ContentState.Phase = .ready) -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(phase: phase, exerciseName: "Bench", setLabel: "Set \(completed + 1)/4", target: nil,
                                               previous: nil, nextUp: nil, nextSetId: nil, restEndsAt: nil, restRemainingS: nil,
                                               restTotalS: nil, completedSets: completed, totalSets: 4, restAdjustS: 15, summary: nil)
    }

    func controller(_ fake: FakeLiveActivities<WorkoutActivityAttributes>) -> WorkoutActivityController {
        let controller = WorkoutActivityController()
        controller.isEnabled = { true }
        controller.client = fake.client
        return controller
    }

    /// Finding: a lock-screen button's update waited for the 0.5 s throttle, after the intent had returned.
    @Test func flushNowSendsTheThrottledUpdateBeforeReturning() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        let controller = controller(fake)
        controller.startOrUpdate(attributes, state: state(0))
        controller.update(state(1))                  // inside the throttle window: held back
        #expect(fake.updates.isEmpty)

        await controller.flushNow()

        #expect(fake.updates.map(\.state.completedSets) == [1])
        try? await Task.sleep(for: .seconds(WorkoutActivityController.minUpdateInterval + 0.2))
        #expect(fake.updates.count == 1)             // the cancelled throttle sends nothing more
    }

    /// Finding: activation reconciles with no live workout once the workout finished, which ended the "Workout done"
    /// activity at once instead of after `finished_dismiss_min`.
    @Test func reconcileLeavesAFinishedActivityToItsDismissalPolicy() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        let controller = controller(fake)
        controller.startOrUpdate(attributes, state: state(0))
        let id = controller.activityId
        controller.finish(state(4, phase: .finished), dismissAfter: 600)
        await controller.settled()
        #expect(fake.ended == [id].compactMap { $0 })

        controller.reconcile(liveWorkoutId: nil)
        await controller.settled()

        #expect(fake.ended.count == 1)
    }

    /// `finished_dismiss_min` 0 (the default): "Workout done" leaves the lock screen with the workout.
    @Test func finishingWithNoKeepTimeEndsTheActivityImmediately() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        let controller = controller(fake)
        controller.startOrUpdate(attributes, state: state(0))
        controller.finish(state(4, phase: .finished), dismissAfter: 0)
        await controller.settled()
        #expect(fake.endPolicies == [.immediate])
    }

    @Test func aKeepTimeBecomesADismissalThatLongAfterNow() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(WorkoutActivityController.dismissalPolicy(after: 0, now: now) == .immediate)
        #expect(WorkoutActivityController.dismissalPolicy(after: 15 * 60, now: now) == .after(now.addingTimeInterval(900)))
    }

    /// Finding: a dismissed (or iOS-ended) activity was adopted and updated forever, so the workout had no activity.
    @Test func aDismissedActivityIsNeitherAdoptedNorUpdated() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        fake.add("old", attributes, state(0), activityState: .dismissed)
        let controller = controller(fake)
        controller.reconcile(liveWorkoutId: "w1")
        #expect(controller.activityId == nil)

        controller.startOrUpdate(attributes, state: state(0))
        let started = controller.activityId
        #expect(started != nil && started != "old")
        fake.set(started ?? "", .dismissed)

        controller.startOrUpdate(attributes, state: state(1))
        await controller.settled()

        #expect(controller.activityId != nil && controller.activityId != started)
        #expect(fake.updates.isEmpty)
    }

    /// perf H2: a burst of changes inside the throttle window builds the state once, when it is sent.
    @Test func aBurstBuildsTheStateOnceWhenItIsSent() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        let controller = controller(fake)
        controller.startOrUpdate(attributes, state: state(0))
        var builds = 0
        for _ in 0..<10 {
            controller.startOrUpdate(attributes) {
                builds += 1
                return state(1)
            }
        }
        #expect(builds == 0)
        await controller.flushNow()
        #expect(builds == 1)
        #expect(fake.updates.map(\.state.completedSets) == [1])
    }

    /// perf H2: a state equal to the one the activity shows is not sent again.
    @Test func anUnchangedStateIsNotSentAgain() async {
        let fake = FakeLiveActivities<WorkoutActivityAttributes>()
        let controller = controller(fake)
        controller.startOrUpdate(attributes, state: state(0))
        controller.update(state(0))
        await controller.flushNow()
        #expect(fake.updates.isEmpty)
        controller.update(state(1))
        await controller.flushNow()
        controller.update(state(1))
        await controller.flushNow()
        #expect(fake.updates.map(\.state.completedSets) == [1])
    }
}
