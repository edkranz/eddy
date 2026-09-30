import Foundation

/// Pure rest-timer state. Time is passed in so tests are deterministic.
struct RestTimerState: Equatable, Sendable {
    private(set) var endsAt: Date?
    private(set) var totalSeconds: TimeInterval = 0

    static let idle = RestTimerState()

    mutating func start(seconds: TimeInterval, now: Date) {
        guard seconds > 0 else { self = .idle; return }
        totalSeconds = seconds
        endsAt = now.addingTimeInterval(seconds)
    }

    /// +/− adjustment. Adjusting to zero or below stops the timer.
    mutating func adjust(by seconds: TimeInterval, now: Date) {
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

    func isRunning(at now: Date) -> Bool { (endsAt ?? .distantPast) > now }

    func remaining(at now: Date) -> TimeInterval {
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// 0 → 1 as the rest elapses.
    func progress(at now: Date) -> Double {
        guard totalSeconds > 0, endsAt != nil else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / totalSeconds))
    }
}
