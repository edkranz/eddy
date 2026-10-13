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
    /// Waits until the changes asked for so far have reached iOS.
    func settle() async
}

extension RestAlertPresenting {
    func settle() async {}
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

    /// `from`: when the rest began, if before now (it then ends that much sooner).
    func start(seconds: Int, detail: String, from start: Date? = nil) {
        self.detail = detail
        Breadcrumbs.add(.workout, "Rest started: \(seconds) s")
        state.start(seconds: TimeInterval(seconds), now: min(start ?? clock(), clock()))
        if let endsAt = state.endsAt {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
        scheduleEndCheck()
        onChange?()
    }

    func adjust(by seconds: Int) {
        Breadcrumbs.add(.workout, "Rest adjusted: \(seconds > 0 ? "+" : "")\(seconds) s")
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
        if wasActive { Breadcrumbs.add(.workout, "Rest ended") }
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

    /// Waits until the rest-over notification matches the timer (a Live Activity button awaits it before its intent
    /// returns, since iOS may suspend the app right after).
    func alertSettled() async {
        await presenter.settle()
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
    /// Settings → Sounds (this iPhone): Eddy's rest-done sound; off, the system sound.
    var eddySound = true
}

/// Production presenter: the `eddy.rest-timer` "Rest over" notification (spec §8.3). Time Sensitive when the build
/// has the entitlement, the setting is on and iOS allows it; otherwise `.active`.
@MainActor
final class SystemRestAlertPresenter: RestAlertPresenting {
    nonisolated static let notificationId = NotificationIdentifiers.restTimer
    /// Read on every change; `AppModel` points it at the notification settings and permission.
    var config: @MainActor () -> RestAlertConfig
    private let center: any NotificationCenterClient
    /// The last queued change. Each waits for the one before, so a cancel is never overtaken by an earlier show's add.
    private var queue: Task<Void, Never>?

    init(center: any NotificationCenterClient = SystemNotificationCenterClient(),
         config: @escaping @MainActor () -> RestAlertConfig = { RestAlertConfig() }) {
        self.center = center
        self.config = config
    }

    /// Seconds until the alert fires: `leadSeconds` before the rest ends, but at least 1 s, so a rest shorter than
    /// the lead still alerts. Nil once the rest is within a second of its end.
    static func fireInterval(remaining: TimeInterval, leadSeconds: Int) -> TimeInterval? {
        guard remaining > 1 else { return nil }
        return max(1, remaining - Double(leadSeconds))
    }

    func show(endsAt: Date, workoutName: String, detail: String) {
        let config = config()
        let request = config.schedules
            ? Self.fireInterval(remaining: endsAt.timeIntervalSinceNow, leadSeconds: config.leadSeconds).map {
                UNNotificationRequest(identifier: Self.notificationId, content: Self.content(detail: detail, config: config),
                                      trigger: UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false))
            }
            : nil
        enqueue { center in
            center.removePending([Self.notificationId])
            if let request { await center.add(request) }
        }
    }

    func cancel() {
        enqueue { center in center.removePending([Self.notificationId]) }
    }

    func settle() async {
        await queue?.value
    }

    private func enqueue(_ work: @escaping @MainActor (any NotificationCenterClient) async -> Void) {
        let previous = queue
        let center = self.center
        queue = Task { @MainActor in
            await previous?.value
            await work(center)
        }
    }

    static func content(detail: String, config: RestAlertConfig) -> UNMutableNotificationContent {
        content(title: "Rest over", body: detail.isEmpty ? "Time for your next set." : detail, config: config)
    }

    /// A live-workout alert (the rest over, a hold's switch or end) delivered per `config`.
    static func content(title: String, body: String, config: RestAlertConfig) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = config.silent ? nil : (config.eddySound ? EddySound.restDone.notificationSound : .default)
        content.threadIdentifier = "workout"
        content.interruptionLevel = config.timeSensitive ? .timeSensitive : .active
        return content
    }
}

/// Eddy's rest-done sound and a success haptic, only while the app is in the foreground (in the background the
/// rest notification plays the same sound). Both follow Settings → Sounds and Haptics; the sound follows the silent
/// switch.
@MainActor
final class SystemRestEndAlert: RestEndAlerting {
    func restEnded() {
        Feedback.restDone()
    }
}

/// Used by previews and the UI-testing launch mode: no system prompts.
@MainActor
final class NoopRestAlertPresenter: RestAlertPresenting {
    func show(endsAt: Date, workoutName: String, detail: String) {}
    func cancel() {}
}
