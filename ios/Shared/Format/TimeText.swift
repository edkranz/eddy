import Foundation

/// Every stretch of time Eddy prints, in one place, so a workout's length, a rest and a hold read the same on every
/// screen and on the Live Activity. Compiled into the app and the widget extension (no app-only helpers in here).
///
/// | Function | For | Reads |
/// |---|---|---|
/// | `duration` | how long a session lasted: a workout, an imported activity | "45 s", "42 min", "1 h 15 min", "10 h" |
/// | `short` | a set's time, a hold, a rest, a rest setting | "45 s", "12.5 s", "1:30" |
/// | `clock` | a paused Live Activity countdown, a pace | "0:45", "1:42", "75:12" |
/// | `paddedClock` | beside the in-app rest and hold countdowns | "00:45", "01:24", "12:34" |
/// | `longClock` | a run's time, the GTG countdown: things that pass an hour | "42:10", "1:02:10" |
///
/// A session is read in words because nobody times a workout to the second; a set, a rest or a run is read as a
/// clock because that is how the timer showed it. A clock matches the countdown it sits beside: the in-app rest and
/// hold cards pad theirs to the `timer` type role's mm:ss ("01:24", `RestTimerBar.Clock.countdown`), so their totals
/// are `paddedClock`; the Live Activity shows the system's own "1:24", so its paused time is `clock`.
/// Non-finite and absurd inputs read as zero (the `Int(safely:)` rule) and negative ones as zero too: a countdown
/// past its end shows "0:00".
enum TimeText {
    /// How long a session lasted: "45 s" under a minute, then whole minutes ("42 min"), then hours and minutes
    /// ("1 h 15 min"; "10 h" on the hour). Minutes round to the nearest, so 59.6 s is "1 min" and 3,599 s is "1 h".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = wholeSeconds(seconds)
        if total < 60 { return "\(total) s" }
        let minutes = Int((Double(total) / 60).rounded(.toNearestOrAwayFromZero))
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// A set's time, a hold or a rest: "45 s" under a minute (a tenth kept, as a hold can be logged as "12.5 s"),
    /// the `clock` from a minute ("1:30", "62:05"): long enough that the timer showed it that way.
    static func short(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, abs(seconds) < maxSeconds else { return "0 s" }
        let tenths = (max(0, seconds) * 10).rounded(.toNearestOrAwayFromZero)
        guard tenths < 600 else { return clock(seconds) }
        let whole = Int(tenths) / 10, tenth = Int(tenths) % 10
        return tenth == 0 ? "\(whole) s" : "\(whole).\(tenth) s"
    }

    /// "0:45", "1:42", "75:12": minutes and zero-padded seconds, the minutes uncapped (a rest or a hold never runs
    /// long enough for hours to help).
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):\(twoDigits(s % 60))"
    }

    /// `clock` of a measured time. Nearest whole second by default; a countdown's total rounds `.up`, as the
    /// countdown itself does (`Text(timerInterval:)` shows 0:01 until the last second is gone), and a pace `.down`
    /// (as a running watch shows it).
    static func clock(_ seconds: TimeInterval, rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> String {
        clock(wholeSeconds(seconds, rounding: rounding))
    }

    /// "01:24", "00:45", "12:34": `clock` with the minutes padded to two digits, the in-app `timer` role's mm:ss.
    static func paddedClock(_ seconds: TimeInterval, rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> String {
        let s = wholeSeconds(seconds, rounding: rounding)
        return "\(twoDigits(s / 60)):\(twoDigits(s % 60))"
    }

    /// "42:10", "1:02:10": `clock` that rolls into hours, for times that pass one.
    static func longClock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h):\(twoDigits(m)):\(twoDigits(s % 60))" : "\(m):\(twoDigits(s % 60))"
    }

    static func longClock(_ seconds: TimeInterval, rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> String {
        longClock(wholeSeconds(seconds, rounding: rounding))
    }

    /// Past this (about 31.7 million years) a time is garbage, not a session: `Int(safely:)`'s bound.
    private static let maxSeconds: Double = 1e15

    private static func wholeSeconds(_ seconds: TimeInterval,
                                     rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Int {
        guard seconds.isFinite, abs(seconds) < maxSeconds else { return 0 }
        return max(0, Int(seconds.rounded(rounding)))
    }

    private static func twoDigits(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }
}
