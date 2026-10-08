import Foundation
import Observation
import UserNotifications

/// The hold's background notifications ("Switch sides", "Hold done"), behind a protocol so HoldTimerController is
/// testable. Like the rest-over alert, the Live Activity follows the timer through `onChange`.
@MainActor
protocol HoldAlertPresenting: AnyObject {
    /// Replaces the pending hold notifications with `alerts`.
    func show(_ alerts: [HoldAlert], exerciseName: String)
    func cancel()
    /// Waits until the changes asked for so far have reached iOS.
    func settle() async
}

extension HoldAlertPresenting {
    func settle() async {}
}

/// Owns the running hold of a timed set in the live workout. `onEvents` writes the seconds into the sets, ticks them
/// and starts the rest that follows (`AppModel+Hold`).
@MainActor
@Observable
final class HoldTimerController {
    private(set) var state = HoldTimerState.idle
    private(set) var exerciseName = ""
    private let presenter: any HoldAlertPresenting
    private let endAlert: (any RestEndAlerting)?
    private let clock: () -> Date
    @ObservationIgnored private var boundaryTask: Task<Void, Never>?
    /// Called with what each change recorded (sides held, the hold finished).
    @ObservationIgnored var onEvents: (@MainActor ([HoldTimerState.Event]) -> Void)?
    /// Called after every change, so the workout Live Activity follows.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    init(presenter: any HoldAlertPresenting, endAlert: (any RestEndAlerting)? = nil, clock: @escaping () -> Date = { .now }) {
        self.presenter = presenter
        self.endAlert = endAlert
        self.clock = clock
    }

    func start(_ segments: [HoldSegment], exerciseName: String) {
        self.exerciseName = exerciseName
        state.start(segments, now: clock())
        changed([])
    }

    /// Stop: records the side so far (then the other side, if any, comes after the switch).
    func stop() {
        changed(state.stop(now: clock()))
    }

    /// "Start now" while switching sides.
    func startNext() {
        state.startNext(now: clock())
        changed([])
    }

    func cancel() {
        guard state.isActive else { return }
        changed(state.cancel(now: clock()))
    }

    /// Finish, discard or sign-out: the hold goes without recording anything or starting a rest.
    func discard() {
        guard state.isActive else { return }
        state = .idle
        changed([])
    }

    /// Called when a side or a switch should be over: records what passed, with the rest-over sound and haptic for a
    /// side that just reached zero (one noticed later played its notification instead).
    func checkBoundary() {
        let now = clock()
        guard let boundary = state.nextBoundary, boundary <= now else { return }
        let events = state.advance(to: now)
        let fresh = events.contains {
            if case .recorded(_, _, true, let at) = $0 { return now.timeIntervalSince(at) <= RestTimerController.alertGrace }
            return false
        }
        if fresh { endAlert?.restEnded() }
        changed(events)
    }

    /// Waits until the hold notifications match the timer.
    func alertSettled() async {
        await presenter.settle()
    }

    var isActive: Bool { state.isActive }

    private func changed(_ events: [HoldTimerState.Event]) {
        let alerts = state.plannedAlerts
        if alerts.isEmpty { presenter.cancel() } else { presenter.show(alerts, exerciseName: exerciseName) }
        scheduleBoundaryCheck()
        if !events.isEmpty { onEvents?(events) }
        onChange?()
    }

    private func scheduleBoundaryCheck() {
        boundaryTask?.cancel()
        guard let boundary = state.nextBoundary else { boundaryTask = nil; return }
        let delay = max(0, boundary.timeIntervalSince(clock()))
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.checkBoundary()
        }
    }
}

/// Production presenter: `eddy.hold-timer.N`, "Switch sides" between the sides and "Hold done" at the end, delivered
/// like the rest-over alert (`RestAlertConfig`: the notification settings, Time Sensitive, Eddy's rest-done sound).
@MainActor
final class SystemHoldAlertPresenter: HoldAlertPresenting {
    /// A hold has at most two sides: a switch and an end.
    nonisolated static let identifiers = (0..<2).map { "\(NotificationIdentifiers.holdTimer)\($0)" }
    var config: @MainActor () -> RestAlertConfig
    private let center: any NotificationCenterClient
    /// The last queued change. Each waits for the one before, so a cancel is never overtaken by an earlier show's add.
    private var queue: Task<Void, Never>?

    init(center: any NotificationCenterClient = SystemNotificationCenterClient(),
         config: @escaping @MainActor () -> RestAlertConfig = { RestAlertConfig() }) {
        self.center = center
        self.config = config
    }

    func show(_ alerts: [HoldAlert], exerciseName: String) {
        let config = config()
        let requests: [UNNotificationRequest] = config.schedules
            ? zip(Self.identifiers, alerts).compactMap { id, alert in
                let interval = alert.at.timeIntervalSinceNow
                guard interval > 1 else { return nil }
                return UNNotificationRequest(identifier: id, content: Self.content(alert, exerciseName: exerciseName, config: config),
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
            }
            : []
        enqueue { center in
            center.removePending(Self.identifiers)
            for request in requests { await center.add(request) }
        }
    }

    func cancel() {
        enqueue { center in center.removePending(Self.identifiers) }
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

    static func content(_ alert: HoldAlert, exerciseName: String, config: RestAlertConfig) -> UNMutableNotificationContent {
        switch alert.kind {
        case .switchSides(let side):
            let next = side.map { $0 == .left ? "left side" : "right side" } ?? "other side"
            return SystemRestAlertPresenter.content(title: "Switch sides", body: "\(exerciseName) · \(next)", config: config)
        case .done:
            return SystemRestAlertPresenter.content(title: "Hold done", body: exerciseName, config: config)
        }
    }
}

/// Used by previews and the UI-testing launch mode: no system prompts.
@MainActor
final class NoopHoldAlertPresenter: HoldAlertPresenting {
    func show(_ alerts: [HoldAlert], exerciseName: String) {}
    func cancel() {}
}
