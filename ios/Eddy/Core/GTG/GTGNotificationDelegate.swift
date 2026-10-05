import Foundation
import SwiftData
import UserNotifications

/// The app's only notification-center delegate. Handles GTG actions (including when iOS launches the app in the
/// background) and decides what shows while the app is in the foreground: GTG banners with sound; the rest-timer
/// notification stays silent because the app plays its own sound and haptic (`SystemRestEndAlert`).
final class GTGNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let container: ModelContainer
    private let afterLog: @Sendable () async -> Void

    init(container: ModelContainer, afterLog: @escaping @Sendable () async -> Void) {
        self.container = container
        self.afterLog = afterLog
        super.init()
    }

    static func action(for actionIdentifier: String, userText: String?) -> GTGAction? {
        switch actionIdentifier {
        case GTGNotificationContent.doneActionID: return .done
        case GTGNotificationContent.skipActionID: return .skip
        case GTGNotificationContent.otherActionID: return .otherReps(userText ?? "")
        default: return nil   // default tap and dismiss: the app just opens
        }
    }

    static func foregroundOptions(identifier: String, category: String) -> UNNotificationPresentationOptions {
        if identifier == SystemRestAlertPresenter.notificationId { return [] }
        return category == GTGNotificationContent.categoryID ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Self.foregroundOptions(identifier: notification.request.identifier,
                               category: notification.request.content.categoryIdentifier)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        guard content.categoryIdentifier == GTGNotificationContent.categoryID,
              let programs = GTGNotificationContent.programs(from: content.userInfo) else { return }
        let userText = (response as? UNTextInputNotificationResponse)?.userText
        guard let action = Self.action(for: response.actionIdentifier, userText: userText) else { return }

        guard let entries = GTGActionParser.entries(for: action, programs: programs) else {
            if let retry = GTGNotificationContent.retryRequest(programs: programs, badText: userText ?? "") {
                try? await center.add(retry)
            }
            return
        }
        do {
            let written = try await GTGLogStore(modelContainer: container).log(entries, at: .now)
            if written > 0 { await afterLog() }
        } catch {
            return
        }
    }
}
