import Foundation
import UserNotifications

/// What iOS currently allows for Eddy's notifications (notifications spec §5.3).
struct NotificationSettingsSnapshot: Equatable, Sendable {
    var status: UNAuthorizationStatus = .notDetermined
    var alert = false
    var sound = false
    var lockScreen = false
    /// False when the build lacks the Time Sensitive entitlement (`.notSupported`) or the user turned it off.
    var timeSensitive = false
    /// The build has the Time Sensitive entitlement (free signing does not).
    var timeSensitiveSupported = false

    /// Scheduling is allowed (authorized, or quietly by provisional permission).
    var canSchedule: Bool { status == .authorized || status == .provisional || status == .ephemeral }
}

/// The parts of `UNUserNotificationCenter` Eddy uses, so every scheduler can run against a fake in tests and in UI-test
/// mode. Generalises M8's `GTGNotificationCenter` (kept as a typealias).
@MainActor
protocol NotificationCenterClient: AnyObject, Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func settingsSnapshot() async -> NotificationSettingsSnapshot
    /// Asks for `[.alert, .sound, .providesAppNotificationSettings]`. Only `NotificationPermissionService` calls it.
    func requestAuthorization() async -> Bool
    func pendingRequests() async -> [UNNotificationRequest]
    func deliveredIdentifiers() async -> [String]
    /// Delivered requests with their content (GTG reads `prompt_at` to clear prompts a later set made stale, §9.8).
    func deliveredRequests() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
    func categories() async -> Set<UNNotificationCategory>
    func setCategories(_ categories: Set<UNNotificationCategory>)
}

extension NotificationCenterClient {
    /// Clients that cannot read delivered content report none, so nothing is cleared.
    func deliveredRequests() async -> [UNNotificationRequest] { [] }
}

typealias GTGNotificationCenter = NotificationCenterClient

@MainActor
final class SystemNotificationCenterClient: NotificationCenterClient {
    private var center: UNUserNotificationCenter { .current() }

    func authorizationStatus() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }

    func settingsSnapshot() async -> NotificationSettingsSnapshot {
        let s = await center.notificationSettings()
        return NotificationSettingsSnapshot(
            status: s.authorizationStatus,
            alert: s.alertSetting == .enabled,
            sound: s.soundSetting == .enabled,
            lockScreen: s.lockScreenSetting == .enabled,
            timeSensitive: s.timeSensitiveSetting == .enabled,
            timeSensitiveSupported: s.timeSensitiveSetting != .notSupported)
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .providesAppNotificationSettings])) ?? false
    }
    func pendingRequests() async -> [UNNotificationRequest] { await center.pendingNotificationRequests() }
    func deliveredIdentifiers() async -> [String] { await center.deliveredNotifications().map(\.request.identifier) }
    func deliveredRequests() async -> [UNNotificationRequest] { await center.deliveredNotifications().map(\.request) }
    func add(_ request: UNNotificationRequest) async { try? await center.add(request) }
    // Most reschedules have nothing to remove: no XPC call for an empty list.
    func removePending(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
    func removeDelivered(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
    func categories() async -> Set<UNNotificationCategory> { await center.notificationCategories() }
    func setCategories(_ categories: Set<UNNotificationCategory>) { center.setNotificationCategories(categories) }
}

typealias SystemGTGNotificationCenter = SystemNotificationCenterClient

/// UI-test mode (spec §12): every notification call goes to memory; permission reads as authorized.
@MainActor
final class InMemoryNotificationCenterClient: NotificationCenterClient {
    var snapshot = NotificationSettingsSnapshot(status: .authorized, alert: true, sound: true, lockScreen: true,
                                                timeSensitive: false, timeSensitiveSupported: false)
    private(set) var pending: [UNNotificationRequest] = []
    private(set) var delivered: [String] = []
    private var categorySet: Set<UNNotificationCategory> = []

    func authorizationStatus() async -> UNAuthorizationStatus { snapshot.status }
    func settingsSnapshot() async -> NotificationSettingsSnapshot { snapshot }
    func requestAuthorization() async -> Bool { snapshot.status = .authorized; return true }
    func pendingRequests() async -> [UNNotificationRequest] { pending }
    func deliveredIdentifiers() async -> [String] { delivered }
    func add(_ request: UNNotificationRequest) async {
        pending.removeAll { $0.identifier == request.identifier }
        pending.append(request)
    }
    func removePending(_ ids: [String]) { pending.removeAll { ids.contains($0.identifier) } }
    func removeDelivered(_ ids: [String]) { delivered.removeAll { ids.contains($0) } }
    func categories() async -> Set<UNNotificationCategory> { categorySet }
    func setCategories(_ categories: Set<UNNotificationCategory>) { categorySet = categories }
}
