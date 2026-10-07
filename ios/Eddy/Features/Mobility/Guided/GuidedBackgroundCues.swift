import Foundation
import UserNotifications

@MainActor
protocol NotificationScheduling: AnyObject {
    /// Asks for alert + sound permission (a no-op prompt-wise once the user has answered).
    func requestAuthorization()
    func add(_ request: UNNotificationRequest)
    func removePending(ids: [String])
}

/// Production cues. Permission goes through the app's one permission flow, and the cues follow the rest-over
/// setting (notifications spec §8.3): none when it is off or notifications are off, no sound when it is silent.
@MainActor
final class SystemNotificationScheduling: NotificationScheduling {
    struct Gate: Sendable {
        var allowed = true
        var silent = false
    }

    private let gate: @MainActor () -> Gate
    private let askPermission: @MainActor () -> Void

    init(gate: @escaping @MainActor () -> Gate = { Gate() }, askPermission: @escaping @MainActor () -> Void = {}) {
        self.gate = gate
        self.askPermission = askPermission
    }

    func requestAuthorization() {
        askPermission()
    }

    func add(_ request: UNNotificationRequest) {
        let gate = gate()
        guard gate.allowed else { return }
        if gate.silent, let content = request.content.mutableCopy() as? UNMutableNotificationContent {
            content.sound = nil
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: request.identifier, content: content, trigger: request.trigger),
                withCompletionHandler: nil)
            return
        }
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
    static let idPrefix = NotificationIdentifiers.guidedPrefix
    static let maxPending = 20

    private let center: NotificationScheduling
    private var prepared = false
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

    /// Lock-screen cues need notification permission; the live-workout rest timer may never have asked for it. Asks
    /// through the explanation screen (`NotificationPermissionService`), never directly.
    func prepare() {
        guard !prepared else { return }
        prepared = true
        center.requestAuthorization()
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
