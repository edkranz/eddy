import Foundation
import UserNotifications

/// What a reschedule changes in a scheduler's pending requests: it removes only the stale ones and adds only the new or
/// changed ones, instead of removing every request and adding ~60 back on each GTG log or sync.
enum PendingRequestDiff {
    /// userInfo key naming the instant a request built with a relative (time-interval) trigger fires. Such a trigger
    /// counts from when it was added, so two requests for the same instant built at different times have different
    /// intervals: an equal content naming the instant is what shows they are the same (GTG prompts carry `prompt_at`).
    static let fireAtKey = "eddy_fire_at"

    struct Plan: Equatable {
        /// Pending identifiers no longer wanted.
        var remove: [String]
        /// Wanted requests missing or different (adding a pending identifier replaces it).
        var add: [UNNotificationRequest]
    }

    /// `pending`: the scheduler's own pending requests; `wanted`: what it should leave pending.
    static func plan(pending: [UNNotificationRequest], wanted: [UNNotificationRequest]) -> Plan {
        let wantedIds = Set(wanted.map(\.identifier))
        let byId = Dictionary(pending.map { ($0.identifier, $0) }, uniquingKeysWith: { _, last in last })
        return Plan(remove: pending.map(\.identifier).filter { !wantedIds.contains($0) },
                    add: wanted.filter { request in byId[request.identifier].map { !isUnchanged($0, request) } ?? true })
    }

    /// The same notification at the same time: identifier, content (value equality: title, body, sound, category,
    /// userInfo…) and trigger.
    static func isUnchanged(_ pending: UNNotificationRequest, _ wanted: UNNotificationRequest) -> Bool {
        guard pending.identifier == wanted.identifier, pending.content.isEqual(wanted.content) else { return false }
        switch (pending.trigger, wanted.trigger) {
        case let (a as UNCalendarNotificationTrigger, b as UNCalendarNotificationTrigger):
            return a.isEqual(b)
        case let (a as UNTimeIntervalNotificationTrigger, b as UNTimeIntervalNotificationTrigger):
            return a.repeats == b.repeats && namesItsInstant(wanted.content)
        case (nil, nil):
            return true
        default:
            return false
        }
    }

    /// When a pending request fires: the instant its content names (a relative trigger counts from when it was added),
    /// else its trigger's next date.
    static func fireDate(_ request: UNNotificationRequest) -> Date? {
        let info = request.content.userInfo
        if let named = ((info[fireAtKey] ?? info[GTGNotificationContent.promptAtKey]) as? String).flatMap(ISO8601.date(from:)) {
            return named
        }
        switch request.trigger {
        case let calendar as UNCalendarNotificationTrigger: return calendar.nextTriggerDate()
        case let interval as UNTimeIntervalNotificationTrigger: return interval.nextTriggerDate()
        default: return nil
        }
    }

    private static func namesItsInstant(_ content: UNNotificationContent) -> Bool {
        content.userInfo[fireAtKey] != nil || content.userInfo[GTGNotificationContent.promptAtKey] != nil
    }

    /// Adds the requests side by side (the center's calls are independent; each replaces a pending one with its id).
    @MainActor
    static func addAll(_ requests: [UNNotificationRequest], to center: any NotificationCenterClient) async {
        let tasks = requests.map { request in
            let box = SendableRequest(request: request)
            return Task { @MainActor in await center.add(box.request) }
        }
        for task in tasks { await task.value }
    }

    /// `UNNotificationRequest` is immutable but not marked Sendable; each one only moves to a main-actor child task.
    private struct SendableRequest: @unchecked Sendable {
        let request: UNNotificationRequest
    }
}
