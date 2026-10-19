import Foundation
import SwiftData
import UserNotifications

/// Where a notification tap (or iOS Settings' "Eddy Notification Settings" link) takes the app. `RootView` consumes it.
enum AppRoute: Equatable, Sendable {
    case today
    case liveWorkout
    case gtgProgram(UUID)
    case notificationSettings
    /// The Fuel tab (Home's protein tile and ring, spec §7 H).
    case fuel
}

/// The app's only notification-center delegate (notifications spec §10.2; formerly `GTGNotificationDelegate`).
/// Routes actions by category, including when iOS launches the app in the background, and decides what shows while
/// the app is in the foreground: GTG prompts as banners with sound; rest over, reminders, plan-ready and hold notes
/// stay hidden (the app is open, and plays its own rest sound and haptic, `SystemRestEndAlert`).
final class EddyNotificationDelegate: NSObject, @preconcurrency UNUserNotificationCenterDelegate, Sendable {
    /// What the delegate asks the app to do. Every closure runs on the main actor's terms inside the app.
    struct Handlers: Sendable {
        /// A GTG set was written (push it now).
        var afterLog: @Sendable () async -> Void = {}
        /// Reps were logged (not a skip): the app plays its "logged" feedback when it is in front.
        var loggedReps: @Sendable () async -> Void = {}
        var snoozeGTG: @Sendable (_ programs: [GTGPromptProgram], _ promptAt: Date?) async -> Void = { _, _ in }
        /// Reminder "Start": starts the plan, or opens Today for a variant group so the user can pick.
        var startPlan: @Sendable (_ planIds: [UUID], _ isVariantGroup: Bool) async -> Void = { _, _ in }
        /// Reminder "Skip today": skips the plan or each variant, then syncs.
        var skipPlans: @Sendable (_ planIds: [UUID]) async -> Void = { _ in }
        var reminderSnoozeMinutes: @Sendable () async -> Int = { NotificationPrefs.defaults.reminderSnoozeMin }
        var route: @Sendable (AppRoute) async -> Void = { _ in }
    }

    private let container: ModelContainer
    private let handlers: Handlers

    init(container: ModelContainer, handlers: Handlers) {
        self.container = container
        self.handlers = handlers
        super.init()
    }

    static func action(for actionIdentifier: String, userText: String?) -> GTGAction? {
        switch actionIdentifier {
        case GTGNotificationContent.doneActionID: return .done
        case GTGNotificationContent.skipActionID: return .skip
        case GTGNotificationContent.otherActionID: return .otherReps(userText ?? "")
        default: return nil   // default tap, snooze and dismiss are handled separately
        }
    }

    static func foregroundOptions(identifier: String, category: String) -> UNNotificationPresentationOptions {
        if identifier == NotificationIdentifiers.restTimer || identifier.hasPrefix(NotificationIdentifiers.holdTimer) { return [] }
        if identifier.hasPrefix(NotificationIdentifiers.test) { return [.banner, .list, .sound] }
        return NotificationIdentifiers.isGTGCategory(category) ? [.banner, .list, .sound] : []
    }

    /// Where a plain tap goes.
    static func route(identifier: String, category: String, programs: [GTGPromptProgram]?) -> AppRoute? {
        if identifier == NotificationIdentifiers.restTimer || identifier.hasPrefix(NotificationIdentifiers.holdTimer) {
            return .liveWorkout
        }
        if NotificationIdentifiers.isGTGCategory(category) {
            if let programs, programs.count == 1 { return .gtgProgram(programs[0].programId) }
            return .today
        }
        if identifier.hasPrefix(NotificationIdentifiers.planReminder) || identifier.hasPrefix(NotificationIdentifiers.planReady)
            || identifier.hasPrefix(NotificationIdentifiers.gtgHold) {
            return .today
        }
        return nil
    }

    // Both async delegate methods (and the handlers they call) are @MainActor: iOS's completion handler, which their
    // @objc thunks call when they return, must run on the main thread. Nonisolated, the thunk called it from the
    // generic executor and UIKit's state-restoration snapshot asserted (TestFlight build 12 crash,
    // `NotificationDelegateThreadingTests`). The conformance is @preconcurrency because the UserNotifications types
    // they receive aren't Sendable; iOS calls the delegate on the main thread.
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Self.foregroundOptions(identifier: notification.request.identifier,
                               category: notification.request.content.categoryIdentifier)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        let handlers = self.handlers
        Task { await handlers.route(.notificationSettings) }
    }

    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let category = request.content.categoryIdentifier
        if NotificationIdentifiers.isGTGCategory(category) {
            await handleGTG(response, center: center)
        } else if NotificationIdentifiers.isPlanReminderCategory(category) {
            await handleReminder(response, center: center)
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
                  let route = Self.route(identifier: request.identifier, category: category, programs: nil) {
            await handlers.route(route)
        }
    }

    @MainActor private func handleGTG(_ response: UNNotificationResponse, center: UNUserNotificationCenter) async {
        let content = response.notification.request.content
        guard let programs = GTGNotificationContent.programs(from: content.userInfo) else { return }
        let promptAt = GTGNotificationContent.promptAt(from: content.userInfo)
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier:
            if let route = Self.route(identifier: response.notification.request.identifier, category: content.categoryIdentifier,
                                      programs: programs) {
                await handlers.route(route)
            }
            return
        case GTGNotificationContent.snoozeActionID:
            await handlers.snoozeGTG(programs, promptAt)
            return
        default:
            break
        }
        let userText = (response as? UNTextInputNotificationResponse)?.userText
        guard let action = Self.action(for: response.actionIdentifier, userText: userText) else { return }

        guard let entries = GTGActionParser.entries(for: action, programs: programs) else {
            if let retry = GTGNotificationContent.retryRequest(programs: programs, badText: userText ?? "", promptAt: promptAt) {
                try? await center.add(retry)
            }
            return
        }
        do {
            let written = try await GTGLogStore(modelContainer: container).log(entries, at: .now, promptAt: promptAt)
            guard written > 0 else { return }
            if entries.contains(where: { $0.status == .done && $0.reps > 0 }) { await handlers.loggedReps() }
            await handlers.afterLog()
        } catch {
            return
        }
    }

    @MainActor private func handleReminder(_ response: UNNotificationResponse, center: UNUserNotificationCenter) async {
        let request = response.notification.request
        let planIds = WorkoutReminderScheduler.planIds(from: request.content.userInfo)
        let isVariant = request.content.userInfo[WorkoutReminderScheduler.variantKey] as? Bool ?? false
        switch response.actionIdentifier {
        case WorkoutReminderScheduler.startActionID:
            await handlers.startPlan(planIds, isVariant)
        case WorkoutReminderScheduler.snoozeActionID:
            let minutes = await handlers.reminderSnoozeMinutes()
            try? await center.add(WorkoutReminderScheduler.snoozeRequest(from: request.content, identifier: request.identifier,
                                                                         minutes: minutes))
        case WorkoutReminderScheduler.skipActionID:
            await handlers.skipPlans(planIds)
        case UNNotificationDefaultActionIdentifier:
            await handlers.route(.today)
        default:
            break
        }
    }
}

typealias GTGNotificationDelegate = EddyNotificationDelegate
