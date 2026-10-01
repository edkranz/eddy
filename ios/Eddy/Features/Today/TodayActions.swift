import Foundation

/// What the Today tab needs from the app shell. AppModel conforms in AppModel+Today.swift; tests use a fake.
@MainActor
protocol TodayWorkoutHost: AnyObject {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws
    func syncSoon()
}

enum TodayActionError: LocalizedError, Equatable {
    case notStartable(PlannedWorkoutStatus)
    case unreadablePlan
    case workoutInProgress

    var errorDescription: String? {
        switch self {
        case .notStartable(let status):
            return "This plan is \(status.rawValue), so it can't be started."
        case .workoutInProgress:
            return "Finish or discard the workout in progress first."
        case .unreadablePlan:
            return "This plan's exercises couldn't be read. Pull down to refresh, or ask Claude to recreate the plan."
        }
    }
}

@MainActor
struct TodayActions {
    let host: any TodayWorkoutHost

    /// Turns the plan into a live workout prefilled from its TemplateDoc, then marks the plan started.
    func start(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        guard let template = plan.templateDoc else { throw TodayActionError.unreadablePlan }
        try host.startPlannedWorkout(name: plan.name, template: template, plannedWorkoutId: plan.id, equipmentProfileId: plan.equipmentProfileId)
        plan.statusValue = .started
        plan.touch()
        host.syncSoon()
    }

    func skip(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        plan.statusValue = .skipped
        plan.touch()
        host.syncSoon()
    }

    func restore(_ plan: PlannedWorkout) {
        guard plan.statusValue == .skipped else { return }
        plan.statusValue = .planned
        plan.touch()
        host.syncSoon()
    }
}
