import AudioToolbox
import Foundation
import Observation
import UIKit
import UserNotifications

/// The rest-over notification, behind a protocol so RestTimerController is testable. The Live Activity is
/// `WorkoutActivityController`'s job (notifications spec §8.1); it follows the timer through `onChange`.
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
    /// Called after every change (start, adjust, pause, resume, skip, end), so the workout Live Activity follows.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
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
        onChange?()
    }

    func adjust(by seconds: Int) {
        state.adjust(by: TimeInterval(seconds), now: clock())
        if state.isPaused {
            // Still paused: nothing to alert until it resumes.
        } else if let endsAt = state.endsAt, state.isRunning(at: clock()) {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
        scheduleEndCheck()
        onChange?()
    }

    /// Pause removes the pending rest-over alert; resume schedules it again (spec §8.3).
    func pause() {
        guard state.isRunning(at: clock()) else { return }
        state.pause(now: clock())
        presenter.cancel()
        scheduleEndCheck()
        onChange?()
    }

    func resume() {
        guard state.isPaused else { return }
        state.resume(now: clock())
        if let endsAt = state.endsAt { presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail) }
        scheduleEndCheck()
        onChange?()
    }

    func togglePause() {
        if state.isPaused { resume() } else { pause() }
    }

    /// After a relaunch: takes back the rest the Live Activity still shows (the timer itself lives in memory). The
    /// rest-over notification of a running rest is still pending, so nothing is scheduled; only an idle timer adopts.
    func restore(_ restored: RestTimerState, detail: String) {
        guard state == .idle, restored != .idle else { return }
        state = restored
        self.detail = detail
        scheduleEndCheck()
        onChange?()
    }

    /// The notification settings changed: the pending rest-over alert follows them (the master switch or "Off"
    /// removes it, spec §12; silent, Time Sensitive and the lead apply at once).
    func refreshAlert() {
        if !state.isPaused, let endsAt = state.endsAt, state.isRunning(at: clock()) {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
    }

    func skip() {
        let wasActive = state != .idle
        state.skip()
        presenter.cancel()
        endTask?.cancel()
        endTask = nil
        if wasActive { onChange?() }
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
    /// Running or paused.
    var isActive: Bool { state.isActive(at: clock()) }
}

/// How the rest-over alert should be delivered right now (notification settings, permission, this device).
struct RestAlertConfig: Equatable, Sendable {
    var schedules = true
    var silent = false
    var timeSensitive = false
    /// Seconds before the rest ends that the alert fires.
    var leadSeconds = 0
}

/// Production presenter: the `eddy.rest-timer` "Rest over" notification (spec §8.3). Time Sensitive when the build
/// has the entitlement, the setting is on and iOS allows it; otherwise `.active`.
@MainActor
final class SystemRestAlertPresenter: RestAlertPresenting {
    nonisolated static let notificationId = NotificationIdentifiers.restTimer
    /// Read on every change; `AppModel` points it at the notification settings and permission.
    var config: @MainActor () -> RestAlertConfig

    init(config: @escaping @MainActor () -> RestAlertConfig = { RestAlertConfig() }) {
        self.config = config
    }

    func show(endsAt: Date, workoutName: String, detail: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        let config = config()
        guard config.schedules else { return }
        let interval = endsAt.timeIntervalSinceNow - Double(config.leadSeconds)
        guard interval > 0.5 else { return }
        center.add(UNNotificationRequest(identifier: Self.notificationId, content: Self.content(detail: detail, config: config),
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)))
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
    }

    static func content(detail: String, config: RestAlertConfig) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = detail.isEmpty ? "Time for your next set." : detail
        content.sound = config.silent ? nil : .default
        content.threadIdentifier = "workout"
        content.interruptionLevel = config.timeSensitive ? .timeSensitive : .active
        return content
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
