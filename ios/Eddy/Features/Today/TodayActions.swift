import Foundation
import SwiftData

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
    case reminderNeedsTime
    case invalidTime

    var errorDescription: String? {
        switch self {
        case .notStartable(let status):
            return "This plan is \(status.rawValue), so it can't be started."
        case .workoutInProgress:
            return "Finish or discard the workout in progress first."
        case .unreadablePlan:
            return "Couldn't read this plan. Pull to refresh."
        case .reminderNeedsTime:
            return "A reminder needs a start time."
        case .invalidTime:
            return "The start time must be a 24-hour time like 17:30."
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

    /// "Time and reminder…" (notifications §6.7): same rules as the server (§6.3). Only a `planned` plan changes; no
    /// time means no reminder. The planned variants of the same session (same date and `variant_group`) change with
    /// it: they share one reminder, so they must share one time.
    func setTime(_ plan: PlannedWorkout, startTime: String?, remindBeforeMin: Int?) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        if let startTime, NotificationScheduler.minutes(fromHHMM: startTime) == nil { throw TodayActionError.invalidTime }
        if remindBeforeMin != nil, startTime == nil { throw TodayActionError.reminderNeedsTime }
        if let minutes = remindBeforeMin, !PlanTime.remindBeforeRange.contains(minutes) { throw TodayActionError.invalidTime }
        var changed = false
        for target in [plan] + Self.plannedVariants(of: plan)
        where target.startTime != startTime || target.remindBeforeMin != remindBeforeMin {
            target.startTime = startTime
            target.remindBeforeMin = remindBeforeMin
            target.touch()
            changed = true
        }
        if changed { host.syncSoon() }
    }

    /// The other live, `planned` plans of `plan`'s variant group on its date (empty outside a group).
    static func plannedVariants(of plan: PlannedWorkout) -> [PlannedWorkout] {
        guard plan.variantGroup != nil, let context = plan.modelContext else { return [] }
        let group: String? = plan.variantGroup
        let date = plan.date
        let id = plan.id
        let planned = PlannedWorkoutStatus.planned.rawValue
        let rows = (try? context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
            $0.deletedAt == nil && $0.date == date && $0.variantGroup == group && $0.status == planned && $0.id != id
        }))) ?? []
        return rows
    }

    func restore(_ plan: PlannedWorkout) {
        guard plan.statusValue == .skipped else { return }
        plan.statusValue = .planned
        plan.touch()
        host.syncSoon()
    }
}
