import Foundation
import Testing
@testable import Eddy

@MainActor
final class FakeWorkoutHost: TodayWorkoutHost {
    var started: [(name: String, planId: UUID, profileId: UUID?)] = []
    var startedDocs: [TemplateDoc] = []
    var syncs = 0
    var failStart = false
    var inProgress = false
    var pulls = 0
    var pullTimeouts: [TimeInterval] = []
    /// Runs inside the pull: a test edits the plan's doc here, as a sync that brought the coach's change would.
    var onPull: (@MainActor () async -> Void)?

    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        if inProgress { throw TodayActionError.workoutInProgress }
        if failStart { throw URLError(.cancelled) }
        started.append((name, plannedWorkoutId, equipmentProfileId))
        startedDocs.append(template)
    }

    func syncSoon() { syncs += 1 }

    func pullBeforeStart(timeout: TimeInterval) async {
        pulls += 1
        pullTimeouts.append(timeout)
        await onPull?()
    }
}

@MainActor
struct TodayActionsTests {
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_max":8}]}]}]}"#.utf8)

    func makePlan(status: PlannedWorkoutStatus = .planned, doc: Data? = nil) -> PlannedWorkout {
        let p = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Push A", status: status, docData: doc ?? docData)
        p.equipmentProfileId = UUID()
        return p
    }

    @Test func startLaunchesAPrefilledWorkoutAndMarksThePlanStarted() async throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        try await TodayActions(host: host).start(plan)
        #expect(host.started.count == 1)
        #expect(host.started[0].name == "Push A")
        #expect(host.started[0].planId == plan.id)
        #expect(host.started[0].profileId == plan.equipmentProfileId)
        #expect(plan.statusValue == .started)
        #expect(plan.needsSync)
        #expect(host.syncs == 1)
    }

    @Test func onlyPlannedPlansCanStart() async {
        let host = FakeWorkoutHost()
        await #expect(throws: TodayActionError.notStartable(.done)) { try await TodayActions(host: host).start(makePlan(status: .done)) }
        #expect(host.started.isEmpty)
    }

    @Test func unreadableDocsDoNotStart() async {
        let host = FakeWorkoutHost()
        let plan = makePlan(doc: Data("{}".utf8))
        await #expect(throws: TodayActionError.unreadablePlan) { try await TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func aWorkoutAlreadyInProgressBlocksTheStart() async {
        let host = FakeWorkoutHost()
        host.inProgress = true
        let plan = makePlan()
        await #expect(throws: TodayActionError.workoutInProgress) { try await TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func failedStartsLeaveThePlanPlanned() async {
        let host = FakeWorkoutHost()
        host.failStart = true
        let plan = makePlan()
        await #expect(throws: URLError.self) { try await TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    // MARK: Pull before starting (#33 - Edit a started plan)

    /// The coach edited the plan minutes ago: the pull brings the new doc, and that is what the athlete starts.
    @Test func startingAPlanUsesTheDocPulledJustBefore() async throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        let revised = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-row","sets":[{"type":"normal","reps_max":10}]}]}]}"#.utf8)
        host.onPull = {
            plan.docData = revised
            plan.docRev = 2
        }
        try await TodayActions(host: host).start(plan)
        #expect(host.pulls == 1)
        #expect(host.pullTimeouts == [3])
        #expect(host.startedDocs.first?.blocks.first?.items.first?.exerciseId == "t-row")
        #expect(plan.statusValue == .started)
    }

    /// Offline or slow: the pull gives up quietly and the athlete starts the doc on the phone.
    @Test func aPullThatChangesNothingStartsTheLocalDoc() async throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        try await TodayActions(host: host).start(plan)
        #expect(host.startedDocs.first?.blocks.first?.items.first?.exerciseId == "t-bench")
        #expect(plan.statusValue == .started)
    }

    /// The pull can find the plan started or skipped elsewhere: nothing starts.
    @Test func aPlanThatIsNoLongerPlannedAfterThePullDoesNotStart() async {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        host.onPull = { plan.statusValue = .skipped }
        await #expect(throws: TodayActionError.notStartable(.skipped)) { try await TodayActions(host: host).start(plan) }
        #expect(host.started.isEmpty)
    }

    /// The coach removed the plan while the pull ran: it is not started, not marked started, and the error says why.
    @Test func aPlanRemovedDuringThePullIsNotStarted() async {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        host.onPull = { plan.deletedAt = .now }
        await #expect(throws: TodayActionError.planRemoved) { try await TodayActions(host: host).start(plan) }
        #expect(host.started.isEmpty)
        #expect(plan.statusValue == .planned)
        #expect(host.syncs == 0)
        #expect(TodayActionError.planRemoved.errorDescription == "Your coach removed this plan.")
    }

    /// A second tap while the first is still pulling is ignored: one workout, one pull.
    @Test func aSecondTapWhileThePullIsRunningDoesNotStartTwice() async throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        var release: CheckedContinuation<Void, Never>?
        host.onPull = { await withCheckedContinuation { release = $0 } }
        let actions = TodayActions(host: host)
        let first = Task { @MainActor in try await actions.start(plan) }
        while release == nil { await Task.yield() }
        try await actions.start(plan)   // the second tap: returns at once, no error
        #expect(host.started.isEmpty)
        release?.resume()
        try await first.value
        #expect(host.started.count == 1)
        #expect(host.pulls == 1)
        #expect(host.syncs == 1)
        // Once the first start is done the guard is gone: a plan restored to planned can start again.
        plan.statusValue = .planned
        host.onPull = nil
        try await actions.start(plan)
        #expect(host.started.count == 2)
    }

    @Test func skipAndRestore() throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        let actions = TodayActions(host: host)
        try actions.skip(plan)
        #expect(plan.statusValue == .skipped)
        #expect(plan.needsSync)
        try actions.restore(plan)
        #expect(plan.statusValue == .planned)
        #expect(host.syncs == 2)
    }
}
