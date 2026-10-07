import Foundation
import Testing
@testable import Eddy

@MainActor
final class FakeWorkoutHost: TodayWorkoutHost {
    var started: [(name: String, planId: UUID, profileId: UUID?)] = []
    var syncs = 0
    var failStart = false
    var inProgress = false

    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        if inProgress { throw TodayActionError.workoutInProgress }
        if failStart { throw URLError(.cancelled) }
        started.append((name, plannedWorkoutId, equipmentProfileId))
    }

    func syncSoon() { syncs += 1 }
}

@MainActor
struct TodayActionsTests {
    let docData = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_max":8}]}]}]}"#.utf8)

    func makePlan(status: PlannedWorkoutStatus = .planned, doc: Data? = nil) -> PlannedWorkout {
        let p = PlannedWorkout(id: UUID(), date: "2026-10-01", name: "Push A", status: status, docData: doc ?? docData)
        p.equipmentProfileId = UUID()
        return p
    }

    @Test func startLaunchesAPrefilledWorkoutAndMarksThePlanStarted() throws {
        let host = FakeWorkoutHost()
        let plan = makePlan()
        try TodayActions(host: host).start(plan)
        #expect(host.started.count == 1)
        #expect(host.started[0].name == "Push A")
        #expect(host.started[0].planId == plan.id)
        #expect(host.started[0].profileId == plan.equipmentProfileId)
        #expect(plan.statusValue == .started)
        #expect(plan.needsSync)
        #expect(host.syncs == 1)
    }

    @Test func onlyPlannedPlansCanStart() {
        let host = FakeWorkoutHost()
        #expect(throws: TodayActionError.notStartable(.done)) { try TodayActions(host: host).start(makePlan(status: .done)) }
        #expect(host.started.isEmpty)
    }

    @Test func unreadableDocsDoNotStart() {
        let host = FakeWorkoutHost()
        let plan = makePlan(doc: Data("{}".utf8))
        #expect(throws: TodayActionError.unreadablePlan) { try TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func aWorkoutAlreadyInProgressBlocksTheStart() {
        let host = FakeWorkoutHost()
        host.inProgress = true
        let plan = makePlan()
        #expect(throws: TodayActionError.workoutInProgress) { try TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
    }

    @Test func failedStartsLeaveThePlanPlanned() {
        let host = FakeWorkoutHost()
        host.failStart = true
        let plan = makePlan()
        #expect(throws: URLError.self) { try TodayActions(host: host).start(plan) }
        #expect(plan.statusValue == .planned)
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
