import Foundation

enum RecoverySummary {
    /// "14 of 22 muscles ready" (ready = ≥ 90%), or "No recovery data yet".
    static func headline(_ muscles: [TrainingState.MuscleState]) -> String {
        guard !muscles.isEmpty else { return "No recovery data yet" }
        let ready = muscles.filter { $0.recoveryPct >= 90 }.count
        return "\(ready) of \(muscles.count) muscles ready"
    }

    /// Up to `limit` muscle names below 90%, least recovered first.
    static func mostFatigued(_ muscles: [TrainingState.MuscleState], names: [String: String], limit: Int = 3) -> [String] {
        muscles.filter { $0.recoveryPct < 90 }
            .sorted { $0.recoveryPct < $1.recoveryPct || ($0.recoveryPct == $1.recoveryPct && $0.id < $1.id) }
            .prefix(limit)
            .map { names[$0.id] ?? $0.id }
    }

    /// "Ready now" when readyAt is nil, otherwise e.g. "Ready Thu 2:50 AM" in `timeZone` (Settings → time zone).
    static func readyText(_ readyAt: Date?, timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        guard let readyAt else { return "Ready now" }
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated).hour().minute()
        return "Ready \(readyAt.formatted(style))"
    }

    /// "3 of 10–20 hard sets"
    static func weeklyText(_ m: TrainingState.MuscleState) -> String {
        "\(NumberText.short(m.weeklyHardSets)) of \(NumberText.short(m.targetMin))–\(NumberText.short(m.targetMax)) hard sets"
    }

    /// "As of 7:02 AM" (today in `timeZone`) or "As of Thu, Oct 1, 7:02 AM" (another day),
    /// plus " · offline" when the last refresh failed.
    static func asOfText(_ asOf: Date?, failed: Bool, timeZone: TimeZone, now: Date = .now,
                         locale: Locale = .autoupdatingCurrent) -> String {
        guard let asOf else { return failed ? "Couldn't load recovery" : "Loading…" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        if !calendar.isDate(asOf, inSameDayAs: now) { style = style.weekday(.abbreviated).day().month(.abbreviated) }
        let base = "As of \(asOf.formatted(style.hour().minute()))"
        return failed ? base + " · offline" : base
    }
}
