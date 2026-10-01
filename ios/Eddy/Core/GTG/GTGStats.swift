import Foundation

struct GTGSetSnapshot: Equatable, Sendable {
    let programId: UUID
    let reps: Int
    let status: GTGSetStatus
    let at: Date
}

extension GTGSet {
    var snapshot: GTGSetSnapshot { GTGSetSnapshot(programId: programId, reps: reps, status: statusValue, at: at) }
}

struct GTGDaySummary: Equatable, Identifiable, Sendable {
    var id: String { date }
    let date: String      // YYYY-MM-DD local
    let sets: Int
    let reps: Int
    let skipped: Int
}

enum GTGStats {
    static func localDateString(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Newest first; `programId == nil` sums across programs.
    static func daySummaries(_ sets: [GTGSetSnapshot], programId: UUID?, now: Date, days: Int, timeZone: TimeZone) -> [GTGDaySummary] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let own = sets.filter { programId == nil || $0.programId == programId }
        let grouped = Dictionary(grouping: own) { localDateString($0.at, calendar: calendar) }
        let today = calendar.startOfDay(for: now)
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = localDateString(day, calendar: calendar)
            let onDay = grouped[key] ?? []
            let done = onDay.filter { $0.status == .done }
            return GTGDaySummary(date: key, sets: done.count, reps: done.reduce(0) { $0 + $1.reps },
                                 skipped: onDay.count - done.count)
        }
    }

    static func today(_ sets: [GTGSetSnapshot], programId: UUID?, now: Date, timeZone: TimeZone) -> GTGDaySummary {
        daySummaries(sets, programId: programId, now: now, days: 1, timeZone: timeZone)[0]
    }

    static func nextPrompt(for programs: [GTGProgramSnapshot], now: Date, timeZone: TimeZone) -> Date? {
        NotificationScheduler.prompts(for: programs, from: now, timeZone: timeZone, limit: 1).first?.fireDate
    }
}
