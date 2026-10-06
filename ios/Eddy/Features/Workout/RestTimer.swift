import Foundation

/// Pure rest-timer state. Time is passed in so tests are deterministic.
struct RestTimerState: Equatable, Sendable {
    private(set) var endsAt: Date?
    private(set) var totalSeconds: TimeInterval = 0
    /// Notifications §8.2: set while paused (the countdown is frozen at this many seconds); `endsAt` is then nil.
    private(set) var pausedRemaining: TimeInterval?

    static let idle = RestTimerState()

    /// A rest read back from the workout Live Activity after the app was killed (notifications §8.1): running until
    /// `endsAt`, or paused with `pausedRemaining` left. Idle when neither is still meaningful at `now`.
    static func restored(endsAt: Date?, pausedRemaining: TimeInterval?, totalSeconds: TimeInterval, now: Date) -> RestTimerState {
        var state = RestTimerState()
        if let pausedRemaining, pausedRemaining > 0 {
            state.pausedRemaining = pausedRemaining
        } else if let endsAt, endsAt > now {
            state.endsAt = endsAt
        } else {
            return .idle
        }
        state.totalSeconds = max(totalSeconds, state.remaining(at: now), 1)
        return state
    }

    mutating func start(seconds: TimeInterval, now: Date) {
        guard seconds > 0 else { self = .idle; return }
        totalSeconds = seconds
        endsAt = now.addingTimeInterval(seconds)
    }

    /// +/− adjustment. Adjusting to zero or below stops the timer. Works while paused too.
    mutating func adjust(by seconds: TimeInterval, now: Date) {
        if let paused = pausedRemaining {
            if paused + seconds <= 0 { self = .idle } else {
                pausedRemaining = paused + seconds
                totalSeconds = max(1, totalSeconds + seconds)
            }
            return
        }
        guard let endsAt, endsAt > now else { return }
        let newEnd = endsAt.addingTimeInterval(seconds)
        if newEnd <= now {
            self = .idle
        } else {
            self.endsAt = newEnd
            totalSeconds = max(1, totalSeconds + seconds)
        }
    }

    mutating func skip() { self = .idle }

    /// Freezes a running rest (Pause on the rest bar or the Live Activity). The workout clock keeps running.
    mutating func pause(now: Date) {
        guard let endsAt, endsAt > now else { return }
        pausedRemaining = endsAt.timeIntervalSince(now)
        self.endsAt = nil
    }

    mutating func resume(now: Date) {
        guard let paused = pausedRemaining else { return }
        pausedRemaining = nil
        endsAt = now.addingTimeInterval(paused)
    }

    var isPaused: Bool { pausedRemaining != nil }

    /// Running or paused: the rest bar and the Live Activity show it.
    func isActive(at now: Date) -> Bool { isPaused || isRunning(at: now) }

    func isRunning(at now: Date) -> Bool { (endsAt ?? .distantPast) > now }

    func remaining(at now: Date) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// 0 → 1 as the rest elapses.
    func progress(at now: Date) -> Double {
        guard totalSeconds > 0, endsAt != nil || pausedRemaining != nil else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / totalSeconds))
    }
}
