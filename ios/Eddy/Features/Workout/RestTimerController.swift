import ActivityKit
import Foundation
import Observation
import UserNotifications

/// Side effects of the rest timer (Live Activity + local notification), behind a protocol
/// so RestTimerController is testable.
@MainActor
protocol RestAlertPresenting: AnyObject {
    func show(endsAt: Date, workoutName: String, detail: String)
    func cancel()
}

/// Owns the running rest timer for the live workout.
@MainActor
@Observable
final class RestTimerController {
    private(set) var state = RestTimerState.idle
    private(set) var detail = ""
    private let presenter: any RestAlertPresenting
    private let clock: () -> Date
    var workoutName = "Workout"

    init(presenter: any RestAlertPresenting, clock: @escaping () -> Date = { .now }) {
        self.presenter = presenter
        self.clock = clock
    }

    func start(seconds: Int, detail: String) {
        self.detail = detail
        state.start(seconds: TimeInterval(seconds), now: clock())
        if let endsAt = state.endsAt {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
    }

    func adjust(by seconds: Int) {
        state.adjust(by: TimeInterval(seconds), now: clock())
        if let endsAt = state.endsAt, state.isRunning(at: clock()) {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
    }

    func skip() {
        state.skip()
        presenter.cancel()
    }

    var isRunning: Bool { state.isRunning(at: clock()) }
}

/// Production presenter: a Live Activity on the lock screen / Dynamic Island plus a
/// local notification when the rest ends.
@MainActor
final class SystemRestAlertPresenter: RestAlertPresenting {
    static let notificationId = "eddy.rest-timer"
    /// Only the ID is kept: an `Activity` isn't Sendable, so it can't be captured into a Task (Xcode 27 rejects that).
    /// Each Task looks the activity up again.
    private var activityId: String?

    private static func activity(_ id: String) -> Activity<RestTimerAttributes>? {
        Activity<RestTimerAttributes>.activities.first { $0.id == id }
    }

    func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func show(endsAt: Date, workoutName: String, detail: String) {
        scheduleNotification(endsAt: endsAt, detail: detail)
        let content = ActivityContent(state: RestTimerAttributes.ContentState(endsAt: endsAt, detail: detail),
                                      staleDate: endsAt.addingTimeInterval(60))
        if let id = activityId {
            Task { await Self.activity(id)?.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activityId = try? Activity.request(attributes: RestTimerAttributes(workoutName: workoutName),
                                               content: content, pushType: nil).id
        }
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        if let id = activityId {
            activityId = nil
            Task { await Self.activity(id)?.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func scheduleNotification(endsAt: Date, detail: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        let interval = endsAt.timeIntervalSinceNow
        guard interval > 0.5 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = detail.isEmpty ? "Time for your next set." : detail
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.notificationId, content: content, trigger: trigger))
    }
}

/// Used by previews and the UI-testing launch mode: no system prompts.
@MainActor
final class NoopRestAlertPresenter: RestAlertPresenting {
    func show(endsAt: Date, workoutName: String, detail: String) {}
    func cancel() {}
}
