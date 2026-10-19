import Foundation

enum GTGMath {
    /// `gtg_programs.max_test_interval_days` bounds and default (the server validates the same range).
    static let maxTestIntervalRange = 7...60
    static let defaultMaxTestIntervalDays = 14

    static func clampedMaxTestInterval(_ days: Int) -> Int {
        min(max(days, maxTestIntervalRange.lowerBound), maxTestIntervalRange.upperBound)
    }

    /// Spec §6 (the server's `gtgMaxTestDue`): an active, unpaused program with no max test in the last `intervalDays`.
    static func maxTestDue(maxTestedAt: Date?, intervalDays: Int, active: Bool, pausedUntil: Date?, now: Date) -> Bool {
        guard active, !(pausedUntil.map { $0 > now } ?? false) else { return false }
        guard let maxTestedAt else { return true }
        return now.timeIntervalSince(maxTestedAt) >= Double(clampedMaxTestInterval(intervalDays)) * 86_400
    }

    /// Mirrors the server: max(1, round(0.5 × max)), half rounds up.
    static func suggestedRepsPerSet(max: Int) -> Int {
        Swift.max(1, Int((0.5 * Double(max)).rounded()))
    }

    /// The reps to suggest, or nil when there is nothing to ask the user.
    static func pendingSuggestion(currentMax: Int?, maxTestedAt: Date?, repsPerSet: Int, handledAt: Date?) -> Int? {
        guard let currentMax, let maxTestedAt else { return nil }
        if let handledAt, handledAt >= maxTestedAt { return nil }
        let suggested = suggestedRepsPerSet(max: currentMax)
        return suggested == repsPerSet ? nil : suggested
    }
}

/// Remembers which max test the user already answered (apply or keep), per program.
enum GTGSuggestionLedger {
    static func key(_ programId: UUID) -> String { "eddy.gtg.suggestionHandled.\(programId.uuidString.lowercased())" }

    static func handledAt(_ programId: UUID, defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key(programId)) as? Date
    }

    static func markHandled(_ programId: UUID, at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: key(programId))
    }
}
