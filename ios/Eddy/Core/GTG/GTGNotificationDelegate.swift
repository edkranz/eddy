import Foundation
import SwiftData
import UserNotifications

/// Handles GTG actions (including when iOS launches the app in the background) and
/// shows GTG banners while the app is in the foreground. Other categories keep the
/// system default of not presenting in the foreground.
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

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.categoryIdentifier == GTGNotificationContent.categoryID ? [.banner, .list, .sound] : []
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
