import CryptoKit
import Foundation
import UserNotifications

/// What the detector remembers about each plan from today on between syncs.
struct PlanReadyEntry: Codable, Equatable, Sendable {
    let updatedAt: Date
    let createdBy: String
    let status: String
    let startTime: String?
    /// `fingerprint(name:doc:)` of the plan: what the session is. Nil in snapshots stored by earlier builds.
    var content: String? = nil
}

struct PlanReadyEvent: Equatable, Sendable {
    let identifier: String
    let title: String
    let body: String
}

/// "Plan ready" (notifications spec §8.4): after a sync pull, compares the plans with the last snapshot and announces
/// a Claude plan for today or tomorrow that is new or materially changed. Pure apart from `content`.
enum PlanReadyDetector {
    /// No "plan ready" when the plan's own reminder fires this soon anyway.
    static let reminderOverlap: TimeInterval = 15 * 60
    nonisolated static let snapshotKey = "notifications.planReady.snapshot"

    static func snapshot(of plans: [ReminderPlan], updatedAt: [UUID: Date], createdBy: [UUID: String],
                         content: [UUID: String] = [:]) -> [String: PlanReadyEntry] {
        Dictionary(plans.map { plan in
            (plan.id.wireString, PlanReadyEntry(updatedAt: updatedAt[plan.id] ?? .distantPast, createdBy: createdBy[plan.id] ?? "user",
                                                status: plan.status.rawValue, startTime: plan.startTime,
                                                content: content[plan.id]))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// A stable digest of the plan's name and doc (keys sorted, so re-encoding the same doc gives the same digest).
    static func fingerprint(name: String, doc: Data) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let canonical = (try? JSONDecoder().decode(JSONValue.self, from: doc)).flatMap { try? encoder.encode($0) } ?? doc
        let digest = SHA256.hash(data: Data(name.utf8) + Data([0]) + canonical)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Events for Claude plans dated today or tomorrow that are `planned` and new, or whose content changed, since
    /// `before`.
    /// `before == nil` (first run, or after sign-out) only records a baseline.
    static func events(before: [String: PlanReadyEntry]?, after: [String: PlanReadyEntry], plans: [ReminderPlan],
                       now: Date, timeZone: TimeZone) -> [PlanReadyEvent] {
        guard let before else { return [] }
        let today = TodayPlanner.localDateString(now, timeZone: timeZone)
        let tomorrow = TodayPlanner.addDays(today, 1)
        var seenGroups = Set<String>()
        var out: [PlanReadyEvent] = []
        for plan in plans where plan.status == .planned && plan.kind != nil && (plan.date == today || plan.date == tomorrow) {
            let key = plan.id.wireString
            guard let entry = after[key], entry.createdBy == "claude" else { continue }
            if let old = before[key] {
                // Only a change to the session itself (name, exercises, sets) is news. A time, reminder or status
                // edit, often the user's own on another device, is not; neither is a snapshot from an earlier build.
                guard let oldContent = old.content, let newContent = entry.content, oldContent != newContent else { continue }
            }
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
        switch plan.kind {
        case .rest, .run: return kindEvent(for: plan, isToday: isToday)
        case .strength, nil: break
        }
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

    /// Rest days and runs (rest-and-run spec §5): "Tomorrow: Rest day" with the note; "Tomorrow: Easy run 8 km at
    /// 06:30" with the targets (or description) and the reminder. Today's adds the rationale, like a session's.
    static func kindEvent(for plan: ReminderPlan, isToday: Bool) -> PlanReadyEvent {
        let day = isToday ? "Today" : "Tomorrow"
        var title = "\(day): \(plan.headline)"
        var body: String
        if plan.kind == .rest {
            body = plan.restNote.map { note in ".!?".contains(note.last ?? ".") ? note : note + "." } ?? "No training planned."
        } else {
            if let startTime = plan.startTime { title += " at \(PlanTime.display(startTime))" }
            let description = plan.run?.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            body = plan.run.flatMap { RunFormat.targets($0, units: plan.units) } ?? (description.isEmpty ? "Planned run" : description)
            if plan.startTime != nil, let minutes = plan.remindBeforeMin {
                body += minutes == 0 ? ", reminder at the start" : ", reminder \(PlanTime.reminderLabel(minutes).lowercased())"
            }
            body += "."
        }
        if isToday, let rationale = plan.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty {
            body += " " + rationale
        }
        return PlanReadyEvent(identifier: NotificationIdentifiers.planReady + plan.id.wireString, title: title, body: body)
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
