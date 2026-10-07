import Foundation

struct ProteinEntry: Equatable, Sendable {
    var at: Date
    var proteinG: Double
}

struct ProteinSummaryValue: Equatable, Sendable {
    var todayG: Double
    var targetG: Double?
    var avg7dG: Double
}

struct DailyProtein: Equatable, Identifiable, Sendable {
    var day: String
    var date: Date
    var totalG: Double
    var id: String { day }
}

/// Mirrors backend/src/engine/protein.ts (spec §7.5, contracts §0.7).
enum ProteinMath {
    static let defaultGPerKg = 1.6
    static let gPerKgRange: ClosedRange<Double> = 1.2...2.2

    static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }

    static func protein(per100g: Double, grams: Double) -> Double { round1(per100g * grams / 100) }

    static func clampGPerKg(_ value: Double) -> Double {
        min(max(round1(value), gPerKgRange.lowerBound), gPerKgRange.upperBound)
    }

    static func target(gPerKg: Double, bodyweightKg: Double?) -> Double? {
        guard let bodyweightKg, bodyweightKg > 0 else { return nil }
        return round1(gPerKg * bodyweightKg)
    }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func dayKey(_ date: Date, _ timeZone: TimeZone) -> String {
        dayKey(date, calendar: calendar(timeZone))
    }

    /// With a calendar built once for a whole list (a `Calendar` per entry was most of a Today redraw's protein cost).
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func totals(_ entries: [ProteinEntry], _ timeZone: TimeZone) -> [String: Double] {
        let calendar = calendar(timeZone)
        var totals: [String: Double] = [:]
        for entry in entries { totals[dayKey(entry.at, calendar: calendar), default: 0] += entry.proteinG }
        return totals
    }

    static func summary(entries: [ProteinEntry], now: Date, timeZone: TimeZone, gPerKg: Double,
                        bodyweightKg: Double?) -> ProteinSummaryValue {
        let totals = totals(entries, timeZone)
        let cal = calendar(timeZone)
        let startOfToday = cal.startOfDay(for: now)
        let prior = (1...7).compactMap { cal.date(byAdding: .day, value: -$0, to: startOfToday) }.map { dayKey($0, calendar: cal) }
        let logged = prior.compactMap { totals[$0] }
        let avg = logged.isEmpty ? 0 : logged.reduce(0, +) / Double(logged.count)
        return ProteinSummaryValue(todayG: round1(totals[dayKey(now, calendar: cal)] ?? 0),
                                   targetG: target(gPerKg: gPerKg, bodyweightKg: bodyweightKg),
                                   avg7dG: round1(avg))
    }

    /// The last `n` local days including today, oldest first (for the 7-day chart).
    static func lastDays(_ n: Int, entries: [ProteinEntry], now: Date, timeZone: TimeZone) -> [DailyProtein] {
        let totals = totals(entries, timeZone)
        let cal = calendar(timeZone)
        let startOfToday = cal.startOfDay(for: now)
        return (0..<n).reversed().compactMap { offset -> DailyProtein? in
            guard let date = cal.date(byAdding: .day, value: -offset, to: startOfToday) else { return nil }
            let key = dayKey(date, calendar: cal)
            return DailyProtein(day: key, date: date, totalG: round1(totals[key] ?? 0))
        }
    }
}
