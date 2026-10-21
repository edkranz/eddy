import Foundation
import SwiftData

/// What the Today tab needs from the app shell. AppModel conforms in AppModel+Today.swift; tests use a fake.
@MainActor
protocol TodayWorkoutHost: AnyObject {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws
    func syncSoon()
    /// Best-effort sync before a plan starts, so a coach's edit made minutes ago is what the athlete starts. Waits at
    /// most `timeout` seconds, never throws, and does nothing visible when offline.
    func pullBeforeStart(timeout: TimeInterval) async
}

enum TodayActionError: LocalizedError, Equatable {
    case notStartable(PlannedWorkoutStatus)
    case unreadablePlan
    case workoutInProgress
    /// The pull found the coach had removed the plan.
    case planRemoved
    case reminderNeedsTime
    case invalidTime
    /// Mark done, Link and Unlink are for planned runs only.
    case notARun
    /// "Link to a run…": the activity must be a live Health run on the plan's date.
    case notLinkable
    /// Restore: the date has a live rest day (the server refuses it with `rest_conflict`).
    case restDayPlanned

    var errorDescription: String? {
        switch self {
        case .restDayPlanned:
            return "A rest day is planned for that date."
        case .notARun:
            return "Only a planned run can be marked done or linked."
        case .notLinkable:
            return "That activity isn't a run on this plan's day."
        case .notStartable(let status):
            return "This plan is \(status.rawValue), so it can't be started."
        case .planRemoved:
            return "Your coach removed this plan."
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

    /// How long Start waits for the pull before it starts the doc on the phone.
    static let pullTimeout: TimeInterval = 3

    /// Plans whose Start is waiting on the pull: a second tap meanwhile is ignored.
    private static var starting: Set<UUID> = []

    /// Pulls (best-effort), then turns the plan into a live workout prefilled from its TemplateDoc, and marks the plan
    /// started. The pull can bring the coach's newer doc, so the doc is read after it; the plan's state is checked
    /// again too, since the pull may find it started or skipped elsewhere. A second call for the same plan while the
    /// first is pulling returns without doing anything.
    func start(_ plan: PlannedWorkout) async throws {
        try Self.requireStartable(plan)
        let id = plan.id
        guard Self.starting.insert(id).inserted else { return }
        defer { Self.starting.remove(id) }
        await host.pullBeforeStart(timeout: Self.pullTimeout)
        try Self.requireStartable(plan)
        guard plan.deletedAt == nil else { throw TodayActionError.planRemoved }
        guard let template = plan.templateDoc else { throw TodayActionError.unreadablePlan }
        try host.startPlannedWorkout(name: plan.name, template: template, plannedWorkoutId: plan.id, equipmentProfileId: plan.equipmentProfileId)
        plan.statusValue = .started
        plan.touch()
        host.syncSoon()
    }

    /// Only a `planned` strength plan starts.
    private static func requireStartable(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned, plan.kindValue == .strength else { throw TodayActionError.notStartable(plan.statusValue) }
    }

    func skip(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        Breadcrumbs.add(.action, "Plan skipped")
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

    /// A skipped plan back to planned, unless its date has a live rest day: a rest day stands alone, so the server
    /// would refuse the restore (`rest_conflict`). Today hides Restore then; this is the backstop.
    func restore(_ plan: PlannedWorkout) throws {
        guard plan.statusValue == .skipped else { return }
        if let context = plan.modelContext {
            let date = plan.date
            let id = plan.id
            let rest = PlanKind.rest.rawValue
            let sameDayRest = (try? context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
                $0.deletedAt == nil && $0.date == date && $0.kind == rest && $0.id != id
            }))) ?? []
            if TodayPlanner.hasLiveRestDay(on: date, in: sameDayRest) { throw TodayActionError.restDayPlanned }
        }
        plan.statusValue = .planned
        plan.touch()
        host.syncSoon()
    }

    // MARK: Runs (rest-and-run spec §3.5): ordinary pushes of the plan row

    /// "Mark done" with no Health run: done and unlocked, so the server can still attach the day's Health run when it
    /// arrives (a watch run often syncs after the user taps Mark done).
    func markRunDone(_ plan: PlannedWorkout) throws {
        guard plan.kindValue == .run else { throw TodayActionError.notARun }
        guard plan.statusValue == .planned else { throw TodayActionError.notStartable(plan.statusValue) }
        plan.activityId = nil
        plan.statusValue = .done
        plan.matchLocked = false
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

    /// "Unlink" or "Mark not done": back to planned with no run, locked so auto-match doesn't re-link it.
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
            && DayKey.string(activity.startedAt, timeZone: timeZone) == date
    }

    /// "Link to a run…" choices for `plan`: the day's runs no other live run plan holds, earliest first. Only runs the
    /// server has stored (pulled back with a `server_seq`): it refuses a link to an activity it doesn't have, and a
    /// clean row (`needsSync == false`) isn't proof of that, since a refused push is clean too.
    static func candidates(for plan: PlannedWorkout, activities: [ImportedActivity], plans: [PlannedWorkout],
                           timeZone: TimeZone) -> [ImportedActivity] {
        let taken = Set(plans.filter { $0.id != plan.id && $0.deletedAt == nil && $0.kindValue == .run }.compactMap(\.activityId))
        return activities
            .filter { $0.serverSeq > 0 && isCandidate($0, on: plan.date, timeZone: timeZone) && !taken.contains($0.id.wireString) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// The live activity a matched plan points at, from `activities` (ids compare case-insensitively).
    static func activity(for plan: PlannedWorkout, in activities: [ImportedActivity]) -> ImportedActivity? {
        guard let id = plan.activityId.flatMap(UUID.init(uuidString:)) else { return nil }
        return activities.first { $0.id == id && $0.deletedAt == nil }
    }
}
