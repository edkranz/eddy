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
    /// Called after every change, so the workout Live Activity follows and the hold is saved with the workout.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    /// Whether a set is still in the workout: a hold whose set is gone is dropped at its next boundary.
    @ObservationIgnored var setExists: (@MainActor (UUID) -> Bool)?

    init(presenter: any HoldAlertPresenting, endAlert: (any RestEndAlerting)? = nil, clock: @escaping () -> Date = { .now }) {
        self.presenter = presenter
        self.endAlert = endAlert
        self.clock = clock
    }

    /// `countdown`: the seconds to get ready first (Settings › Hold countdown). `restAfter`: the rest that follows the
    /// hold, for the background "Rest over" alert (`AppModel+Hold`).
    func start(_ segments: [HoldSegment], countdown: Int = 0, restAfter: Int? = nil, exerciseName: String) {
        self.exerciseName = exerciseName
        state.start(segments, countdown: TimeInterval(countdown), restAfter: restAfter.map(TimeInterval.init), now: clock())
        changed([])
    }

    /// After a relaunch: takes back the hold saved with the workout (the timer itself lives in memory) and catches it
    /// up, logging what ran out meanwhile. With nothing to take back, the hold notifications still pending go.
    func restore(_ saved: HoldTimerState?, exerciseName: String) {
        guard !state.isActive else { return }
        guard let saved, saved.isActive else { presenter.cancel(); return }
        self.exerciseName = exerciseName
        state = saved
        if let boundary = state.nextBoundary, boundary <= clock() { checkBoundary() } else { changed([]) }
    }

    /// Stop: records the side so far (then the other side, if any, comes after the switch). Counting down, nothing.
    func stop() {
        changed(state.stop(now: clock()))
    }

    /// "Start now" while counting down or switching sides.
    func startNext() {
        state.startNext(now: clock())
        changed([])
    }

    /// −5 s / +5 s on the running count-in (this hold only; the Settings default is unchanged).
    func adjustCountdown(by seconds: TimeInterval) {
        state.adjustCountdown(by: seconds, now: clock())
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

    /// Sets were removed from the workout: a hold on any of them goes.
    func discard(ifCovers removed: Set<UUID>) {
        if state.segments.contains(where: { removed.contains($0.setId) }) { discard() }
    }

    /// A set's Done (in the app or on the lock screen). On the side being held it stops the hold, which logs the time
    /// so far: returns true, the tick is consumed. On the side the hold is counting down or switching to, the hold goes
    /// and the tick is the set's own: false, as without a hold.
    func setTicked(_ setId: UUID) -> Bool {
        guard state.currentSetId == setId, let phase = state.phase else { return false }
        guard case .holding = phase else {
            discard()
            return false
        }
        stop()
        return true
    }

    /// The notification settings changed: the pending hold alerts follow them.
    func refreshAlerts() {
        let alerts = state.plannedAlerts
        if alerts.isEmpty { presenter.cancel() } else { presenter.show(alerts, exerciseName: exerciseName) }
    }

    /// Called when the countdown, a side or a switch should be over: records what passed, with the rest-over sound and
    /// haptic for a countdown that just ended (go: the user is in position, not looking at the screen) or a side that
    /// just reached zero. An end noticed later gets none (a side's played its notification).
    func checkBoundary() {
        let now = clock()
        guard let boundary = state.nextBoundary, boundary <= now else { return }
        if let id = state.currentSetId, setExists?(id) == false { discard(); return }
        let isFresh = { (at: Date) in now.timeIntervalSince(at) <= RestTimerController.alertGrace }
        let go = if case .countdown(_, let endsAt, _) = state.phase { isFresh(endsAt) } else { false }
        let events = state.advance(to: now)
        let fresh = go || events.contains {
            if case .recorded(_, _, true, let at) = $0 { return isFresh(at) }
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
        refreshAlerts()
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
