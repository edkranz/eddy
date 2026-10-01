import Foundation

/// Wire timestamps: ISO-8601 UTC with milliseconds, e.g. 2026-09-30T21:04:05.123Z.
enum ISO8601 {
    private static let withMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
    private static let withoutMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: false, timeZone: .gmt)

    /// Rounds to the nearest millisecond. (Date.ISO8601FormatStyle truncates, so a parsed
    /// ".123" can print as ".122" because of binary floating point; that would break
    /// last-writer-wins comparisons after a round trip.)
    static func string(from date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
        var (seconds, millis) = ms.quotientAndRemainder(dividingBy: 1000)
        if millis < 0 { seconds -= 1; millis += 1000 }
        let whole = Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(withoutMillis)   // "…:20Z"
        return String(whole.dropLast()) + String(format: ".%03dZ", Int(millis))
    }

    /// Accepts timestamps with or without fractional seconds.
    static func date(from string: String) -> Date? {
        if let d = try? withMillis.parse(string) { return d }
        return try? withoutMillis.parse(string)
    }

    /// Local calendar date `YYYY-MM-DD` in the given time zone.
    static func localDate(_ date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
