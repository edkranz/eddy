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
    /// Mark done, Link and Unlink are for planned runs only.
    case notARun
    /// "Link to a run…": the activity must be a live Health run on the plan's date.
    case notLinkable

    var errorDescription: String? {
        switch self {
        case .notARun:
            return "Only a planned run can be marked done or linked."
        case .notLinkable:
            return "That activity isn't a run on this plan's day."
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
        guard plan.statusValue == .planned, plan.kindValue == .strength else { throw TodayActionError.notStartable(plan.statusValue) }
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

    // MARK: Runs (rest-and-run spec §3.5): ordinary pushes of the plan row

    /// "Mark done" with no Health run: done, and locked so the server's auto-match leaves it alone.
    func markRunDone(_ plan: PlannedWorkout) throws {
        guard plan.kindValue == .run else { throw TodayActionError.notARun }
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        plan.statusValue = .done
        plan.matchLocked = true
        plan.touch()
        host.syncSoon()
    }

    /// "Link to a run…": the plan takes this Health run (a live, non-duplicate run on the plan's date in `timeZone`)
    /// and is done, locked against auto-match.
    func linkRun(_ plan: PlannedWorkout, to activity: ImportedActivity, timeZone: TimeZone) throws {
        guard plan.kindValue == .run else { throw TodayActionError.notARun }
        guard RunMatching.isCandidate(activity, on: plan.date, timeZone: timeZone) else { throw TodayActionError.notLinkable }
        plan.activityId = activity.id.wireString
        plan.statusValue = .done
        plan.matchLocked = true
        plan.touch()
        host.syncSoon()
    }

    /// "Unlink" (or undoing a manual Mark done): back to planned with no run, locked so auto-match doesn't re-link it.
    func unlinkRun(_ plan: PlannedWorkout) throws {
        guard plan.kindValue == .run else { throw TodayActionError.notARun }
        plan.activityId = nil
        plan.statusValue = .planned
        plan.matchLocked = true
        plan.touch()
        host.syncSoon()
    }
}

/// Health runs and run plans (rest-and-run spec §3.5). The server matches; the app only offers manual links.
enum RunMatching {
    /// A live, non-duplicate Health run that started on local `date` in `timeZone`.
    static func isCandidate(_ activity: ImportedActivity, on date: String, timeZone: TimeZone) -> Bool {
        activity.type == "run" && activity.deletedAt == nil && !activity.isDuplicate
            && TodayPlanner.localDateString(activity.startedAt, timeZone: timeZone) == date
    }

    /// "Link to a run…" choices for `plan`: the day's runs no other live run plan holds, earliest first.
    static func candidates(for plan: PlannedWorkout, activities: [ImportedActivity], plans: [PlannedWorkout],
                           timeZone: TimeZone) -> [ImportedActivity] {
        let taken = Set(plans.filter { $0.id != plan.id && $0.deletedAt == nil && $0.kindValue == .run }.compactMap(\.activityId))
        return activities
            .filter { isCandidate($0, on: plan.date, timeZone: timeZone) && !taken.contains($0.id.wireString) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// The live activity a matched plan points at, from `activities` (ids compare case-insensitively).
    static func activity(for plan: PlannedWorkout, in activities: [ImportedActivity]) -> ImportedActivity? {
        guard let id = plan.activityId.flatMap(UUID.init(uuidString:)) else { return nil }
        return activities.first { $0.id == id && $0.deletedAt == nil }
    }
}
