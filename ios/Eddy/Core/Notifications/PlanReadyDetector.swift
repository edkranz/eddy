import Foundation
import UserNotifications

/// What the detector remembers about each of today's and tomorrow's plans between syncs.
struct PlanReadyEntry: Codable, Equatable, Sendable {
    let updatedAt: Date
    let createdBy: String
    let status: String
    let startTime: String?
}

struct PlanReadyEvent: Equatable, Sendable {
    let identifier: String
    let title: String
    let body: String
}

/// "Plan ready" (notifications spec §8.4): after a sync pull, compares today's and tomorrow's plans with the last
/// snapshot and announces a Claude plan that is new or materially changed. Pure apart from `content`.
enum PlanReadyDetector {
    /// No "plan ready" when the plan's own reminder fires this soon anyway.
    static let reminderOverlap: TimeInterval = 15 * 60
    nonisolated static let snapshotKey = "notifications.planReady.snapshot"

    static func snapshot(of plans: [ReminderPlan], updatedAt: [UUID: Date], createdBy: [UUID: String]) -> [String: PlanReadyEntry] {
        Dictionary(plans.map { plan in
            (plan.id.wireString, PlanReadyEntry(updatedAt: updatedAt[plan.id] ?? .distantPast, createdBy: createdBy[plan.id] ?? "user",
                                                status: plan.status.rawValue, startTime: plan.startTime))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Events for Claude plans dated today or tomorrow that are `planned` and new or changed since `before`.
    /// `before == nil` (first run, or after sign-out) only records a baseline.
    static func events(before: [String: PlanReadyEntry]?, after: [String: PlanReadyEntry], plans: [ReminderPlan],
                       now: Date, timeZone: TimeZone) -> [PlanReadyEvent] {
        guard let before else { return [] }
        let today = TodayPlanner.localDateString(now, timeZone: timeZone)
        let tomorrow = TodayPlanner.addDays(today, 1)
        var seenGroups = Set<String>()
        var out: [PlanReadyEvent] = []
        for plan in plans where plan.status == .planned && (plan.date == today || plan.date == tomorrow) {
            let key = plan.id.wireString
            guard let entry = after[key], entry.createdBy == "claude" else { continue }
            if let old = before[key], old.updatedAt == entry.updatedAt, old.status == entry.status,
               old.startTime == entry.startTime { continue }
            if let group = plan.variantGroup {
                guard seenGroups.insert("\(plan.date)|\(group)").inserted else { continue }
            }
            if let timing = WorkoutReminderScheduler.timing(of: plan, timeZone: timeZone),
               timing.fire > now, timing.fire.timeIntervalSince(now) <= reminderOverlap { continue }
            out.append(event(for: plan, isToday: plan.date == today, others: plans.filter {
                $0.id != plan.id && $0.status == .planned && $0.date == plan.date && $0.variantGroup != nil && $0.variantGroup == plan.variantGroup
            }))
        }
        return out
    }

    static func event(for plan: ReminderPlan, isToday: Bool, others: [ReminderPlan] = []) -> PlanReadyEvent {
        var names: [String] = []
        for name in ([plan] + others).map(\.name) where !names.contains(name) { names.append(name) }
        var lead = WorkoutReminderScheduler.orList(names)
        if let startTime = plan.startTime {
            lead += " at \(PlanTime.display(startTime))"
            if let minutes = plan.remindBeforeMin {
                lead += minutes == 0 ? ", reminder at the start" : ", reminder \(PlanTime.reminderLabel(minutes).lowercased())"
            }
        }
        var body = lead + "."
        if isToday, let rationale = plan.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty {
            body += " " + rationale
        }
        return PlanReadyEvent(identifier: NotificationIdentifiers.planReady + plan.id.wireString,
                              title: isToday ? "Today's plan is ready" : "Tomorrow's plan is ready", body: body)
    }

    static func request(for event: PlanReadyEvent) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.body
        content.threadIdentifier = "plan"
        content.interruptionLevel = .passive
        return UNNotificationRequest(identifier: event.identifier, content: content, trigger: nil)
    }

    // MARK: Stored snapshot

    static func load(_ defaults: UserDefaults) -> [String: PlanReadyEntry]? {
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode([String: PlanReadyEntry].self, from: data)
    }

    static func store(_ snapshot: [String: PlanReadyEntry], in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(snapshot), forKey: snapshotKey)
    }
}
