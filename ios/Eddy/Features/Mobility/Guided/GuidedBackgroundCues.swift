import Foundation
import UserNotifications

@MainActor
protocol NotificationScheduling: AnyObject {
    func add(_ request: UNNotificationRequest)
    func removePending(ids: [String])
}

@MainActor
final class SystemNotificationScheduling: NotificationScheduling {
    func add(_ request: UNNotificationRequest) {
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func removePending(ids: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}

/// While the app is suspended (screen locked), upcoming step starts fire as local notifications with sound.
/// On return the player cancels them and catches up by wall clock. No background-audio mode is needed.
@MainActor
final class GuidedBackgroundCues {
    static let idPrefix = "eddy.guided."
    static let maxPending = 20

    private let center: NotificationScheduling
    private(set) var scheduledIds: [String] = []

    init(center: NotificationScheduling) { self.center = center }

    convenience init() { self.init(center: SystemNotificationScheduling()) }

    static func requests(for boundaries: [GuidedPlayerMachine.Boundary], now: Date) -> [UNNotificationRequest] {
        boundaries.prefix(maxPending).enumerated().compactMap { item -> UNNotificationRequest? in
            let delay = item.element.fireAt.timeIntervalSince(now)
            guard delay >= 1 else { return nil }
            let content = UNMutableNotificationContent()
            content.title = "Eddy"
            content.body = item.element.text
            content.sound = .default
            return UNNotificationRequest(
                identifier: idPrefix + String(item.offset), content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
        }
    }

    func schedule(_ boundaries: [GuidedPlayerMachine.Boundary], now: Date) {
        cancel()
        let requests = Self.requests(for: boundaries, now: now)
        for request in requests { center.add(request) }
        scheduledIds = requests.map(\.identifier)
    }

    func cancel() {
        guard !scheduledIds.isEmpty else { return }
        center.removePending(ids: scheduledIds)
        scheduledIds = []
    }
}
