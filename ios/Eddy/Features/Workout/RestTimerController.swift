import ActivityKit
import AudioToolbox
import Foundation
import Observation
import UIKit
import UserNotifications

/// Side effects of the rest timer (Live Activity + local notification), behind a protocol
/// so RestTimerController is testable.
@MainActor
protocol RestAlertPresenting: AnyObject {
    func show(endsAt: Date, workoutName: String, detail: String)
    func cancel()
}

/// The in-app end-of-rest alert (sound and haptic) while the app is open.
@MainActor
protocol RestEndAlerting: AnyObject {
    func restEnded()
}

/// Owns the running rest timer for the live workout.
@MainActor
@Observable
final class RestTimerController {
    private(set) var state = RestTimerState.idle
    private(set) var detail = ""
    private let presenter: any RestAlertPresenting
    private let endAlert: (any RestEndAlerting)?
    private let clock: () -> Date
    @ObservationIgnored private var endTask: Task<Void, Never>?
    var workoutName = "Workout"

    /// An end noticed later than this (the app was in the background) gets no in-app alert: the notification played.
    static let alertGrace: TimeInterval = 3

    init(presenter: any RestAlertPresenting, endAlert: (any RestEndAlerting)? = nil, clock: @escaping () -> Date = { .now }) {
        self.presenter = presenter
        self.endAlert = endAlert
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
        scheduleEndCheck()
    }

    func adjust(by seconds: Int) {
        state.adjust(by: TimeInterval(seconds), now: clock())
        if let endsAt = state.endsAt, state.isRunning(at: clock()) {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
        scheduleEndCheck()
    }

    func skip() {
        state.skip()
        presenter.cancel()
        endTask?.cancel()
        endTask = nil
    }

    /// Called when the rest should be over: alerts once (if the end is fresh) and clears the timer.
    func checkEnded() {
        guard let endsAt = state.endsAt else { return }
        let now = clock()
        guard now >= endsAt else { return }
        if now.timeIntervalSince(endsAt) <= Self.alertGrace { endAlert?.restEnded() }
        skip()
    }

    private func scheduleEndCheck() {
        endTask?.cancel()
        guard let endsAt = state.endsAt else { endTask = nil; return }
        let delay = max(0, endsAt.timeIntervalSince(clock()))
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.checkEnded()
        }
    }

    var isRunning: Bool { state.isRunning(at: clock()) }
}

/// Production presenter: a Live Activity on the lock screen / Dynamic Island plus a
/// local notification when the rest ends.
@MainActor
final class SystemRestAlertPresenter: RestAlertPresenting {
    nonisolated static let notificationId = "eddy.rest-timer"
    /// Only the ID is kept: an `Activity` isn't Sendable, so it can't be captured into a Task (Xcode 27 rejects that).
    /// Each Task looks the activity up again.
    private var activityId: String?

    /// Nonisolated, so the looked-up Activity stays local to this function and is never sent across isolation domains.
    private nonisolated static func update(_ id: String, _ content: ActivityContent<RestTimerAttributes.ContentState>) async {
        guard let activity = Activity<RestTimerAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(content)
    }

    private nonisolated static func end(_ id: String) async {
        guard let activity = Activity<RestTimerAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func show(endsAt: Date, workoutName: String, detail: String) {
        scheduleNotification(endsAt: endsAt, detail: detail)
        let content = ActivityContent(state: RestTimerAttributes.ContentState(endsAt: endsAt, detail: detail),
                                      staleDate: endsAt.addingTimeInterval(60))
        if let id = activityId {
            Task { await Self.update(id, content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activityId = try? Activity.request(attributes: RestTimerAttributes(workoutName: workoutName),
                                               content: content, pushType: nil).id
        }
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        if let id = activityId {
            activityId = nil
            Task { await Self.end(id) }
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

/// A short system sound and a success haptic, only while the app is in the foreground
/// (in the background the rest notification plays its own sound).
@MainActor
final class SystemRestEndAlert: RestEndAlerting {
    /// "Tri-tone", short and audible over gym music.
    static let soundId: SystemSoundID = 1007

    func restEnded() {
        guard UIApplication.shared.applicationState == .active else { return }
        AudioServicesPlaySystemSound(Self.soundId)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Used by previews and the UI-testing launch mode: no system prompts.
@MainActor
final class NoopRestAlertPresenter: RestAlertPresenting {
    func show(endsAt: Date, workoutName: String, detail: String) {}
    func cancel() {}
}
