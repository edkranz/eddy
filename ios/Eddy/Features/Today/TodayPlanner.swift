import Foundation
import SwiftData

/// Alternative plans for one session: several share a variant_group; a plan without one forms its own group.
struct PlanGroup: Identifiable {
    let id: String
    let variants: [PlannedWorkout]
}

struct PlanDay: Identifiable {
    let date: String
    let groups: [PlanGroup]
    var id: String { date }
}

enum TodayPlanner {
    private static let utc = TimeZone(identifier: "UTC")!

    static func localDateString(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func addDays(_ date: String, _ days: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let shifted = calendar.date(byAdding: .day, value: days, to: start) else { return date }
        return localDateString(shifted, timeZone: utc)
    }

    /// The day's sessions (strength, runs and rest), one group per session, in start-time order: untimed sessions
    /// last, ties in the order they were created. Plans of a kind this build doesn't know are left out.
    static func groups(on date: String, from plans: [PlannedWorkout]) -> [PlanGroup] {
        var order: [String] = []
        var buckets: [String: [PlannedWorkout]] = [:]
        let day = plans
            .filter { $0.date == date && $0.deletedAt == nil && $0.kindValue != nil }
            .sorted { $0.createdAt < $1.createdAt }
        for plan in day {
            let key = plan.variantGroup ?? plan.id.uuidString
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(plan)
        }
        let groups = order.map { PlanGroup(id: $0, variants: buckets[$0] ?? []) }
        let starts = groups.map { group in
            group.variants.compactMap { $0.startTime.flatMap(NotificationScheduler.minutes(fromHHMM:)) }.min()
        }
        return groups.indices.sorted { a, b in
            switch (starts[a], starts[b]) {
            case let (x?, y?) where x != y: x < y
            case (.some, nil): true
            case (nil, .some): false
            default: a < b
            }
        }.map { groups[$0] }
    }

    /// `date` has a live rest day (not deleted, not skipped). A rest day stands alone, so a skipped plan on that date
    /// can't be restored (the server refuses it with `rest_conflict`).
    static func hasLiveRestDay(on date: String, in plans: [PlannedWorkout]) -> Bool {
        plans.contains { $0.date == date && $0.deletedAt == nil && $0.kindValue == .rest && $0.statusValue != .skipped }
    }

    /// A started or finished variant wins, then the user's last chosen profile, then the first plan.
    static func defaultVariant(in group: PlanGroup, preferredProfileId: UUID?) -> PlannedWorkout {
        if let active = group.variants.first(where: { $0.statusValue == .started || $0.statusValue == .done }) { return active }
        if let preferredProfileId, let match = group.variants.first(where: { $0.equipmentProfileId == preferredProfileId }) { return match }
        return group.variants[0]
    }

    static func upcoming(from start: String, days: Int, plans: [PlannedWorkout]) -> [PlanDay] {
        (0..<days).map { offset in
            let date = addDays(start, offset)
            return PlanDay(date: date, groups: groups(on: date, from: plans))
        }
    }

    /// "Thu, 1 Oct" in the device locale.
    static func displayTitle(for date: String) -> String {
        guard let instant = try? Date("\(date)T12:00:00Z", strategy: .iso8601) else { return date }
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = utc
        return instant.formatted(style)
    }
}

@MainActor
enum PlanStatusReconciler {
    /// Marks planned or started plans as done when a finished workout references them. Returns how many changed.
    @discardableResult
    static func reconcile(plans: [PlannedWorkout], finishedPlanIds: Set<UUID>) -> Int {
        var changed = 0
        for plan in plans where plan.deletedAt == nil && finishedPlanIds.contains(plan.id) {
            guard plan.statusValue == .planned || plan.statusValue == .started else { continue }
            plan.statusValue = .done
            plan.touch()
            changed += 1
        }
        return changed
    }

    /// A discarded live workout leaves no history, so its plan goes back to planned (the server refuses to unlock a
    /// started plan for Claude, so only the app can do this). Returns true when the plan changed.
    @discardableResult
    static func release(planId: UUID, in context: ModelContext) -> Bool {
        guard let plan = try? PlannedWorkout.find(id: planId, in: context), plan.statusValue == .started else { return false }
        plan.statusValue = .planned
        plan.touch()
        return true
    }

    /// A finished live workout completes its plan. Returns true when the plan changed.
    @discardableResult
    static func markDone(planId: UUID, in context: ModelContext) -> Bool {
        guard let plan = try? PlannedWorkout.find(id: planId, in: context) else { return false }
        return reconcile(plans: [plan], finishedPlanIds: [planId]) == 1
    }
}

