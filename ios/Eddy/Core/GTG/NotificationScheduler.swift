import Foundation

struct GTGProgramSnapshot: Sendable, Equatable, Identifiable {
    let id: UUID
    let exerciseId: String
    let exerciseName: String
    let repsPerSet: Int
    let windowStart: String      // "HH:MM" local
    let windowEnd: String        // "HH:MM" local
    let intervalMin: Int
    let weekdays: Set<Int>       // ISO 1 = Monday … 7 = Sunday
}

struct GTGPrompt: Sendable, Equatable {
    let fireDate: Date
    let programIDs: [UUID]
}

/// Pure GTG schedule computation. No UserNotifications, no SwiftData.
enum NotificationScheduler {
    /// Rolling window refilled on app open and background refresh (spec §10: 2–3 days).
    static let horizon: TimeInterval = 72 * 3600
    /// Hard cap for GTG requests; iOS keeps only the 64 soonest pending requests.
    static let maxGTGRequests = 56
    /// Total pending requests we allow ourselves (rest timer + GTG), leaving 4 spare.
    static let maxPendingTotal = 60
    /// An "active" workout older than this is treated as abandoned and does not suppress prompts.
    static let staleWorkoutAfter: TimeInterval = 4 * 3600

    static func minutes(fromHHMM string: String) -> Int? {
        let parts = string.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func hhmm(fromMinutes minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Calendar weekday (1 = Sunday) → ISO weekday (1 = Monday … 7 = Sunday).
    static func isoWeekday(_ calendarWeekday: Int) -> Int {
        ((calendarWeekday + 5) % 7) + 1
    }

    static func budget(otherPending: Int) -> Int {
        max(0, min(maxGTGRequests, maxPendingTotal - otherPending))
    }

    /// While a (non-stale) workout is active, suppress prompts until the next local midnight.
    static func suppressUntil(activeWorkoutStartedAt started: Date?, now: Date, timeZone: TimeZone) -> Date? {
        guard let started, now.timeIntervalSince(started) < staleWorkoutAfter else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
    }

    /// The instant of local wall time `minute` on `day`, or nil when that time does not exist (DST gap).
    /// Repeated times resolve to their first occurrence.
    static func wallClock(_ minute: Int, on day: Date, calendar: Calendar) -> Date? {
        let hour = minute / 60
        let min = minute % 60
        guard let date = calendar.date(bySettingHour: hour, minute: min, second: 0, of: day,
                                       matchingPolicy: .nextTime, repeatedTimePolicy: .first,
                                       direction: .forward) else { return nil }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        guard parts.hour == hour, parts.minute == min, calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    static func prompts(
        for programs: [GTGProgramSnapshot],
        from now: Date,
        timeZone: TimeZone,
        horizon: TimeInterval = NotificationScheduler.horizon,
        limit: Int = NotificationScheduler.maxGTGRequests,
        suppressUntil: Date? = nil
    ) -> [GTGPrompt] {
        guard limit > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let end = now.addingTimeInterval(horizon)
        var byDate: [Date: Set<UUID>] = [:]
        var day = calendar.startOfDay(for: now)

        while day < end {
            let weekday = isoWeekday(calendar.component(.weekday, from: day))
            for program in programs where program.weekdays.contains(weekday) {
                guard let start = minutes(fromHHMM: program.windowStart),
                      let stop = minutes(fromHHMM: program.windowEnd),
                      stop > start, program.intervalMin > 0 else { continue }
                var minute = start
                while minute <= stop {
                    if let fire = wallClock(minute, on: day, calendar: calendar),
                       fire > now, fire < end,
                       suppressUntil.map({ fire >= $0 }) ?? true {
                        byDate[fire, default: []].insert(program.id)
                    }
                    minute += program.intervalMin
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        return byDate.keys.sorted().prefix(limit).map { date in
            GTGPrompt(fireDate: date, programIDs: byDate[date, default: []].sorted { $0.uuidString < $1.uuidString })
        }
    }
}

extension GTGProgram {
    func snapshot(exerciseName: String) -> GTGProgramSnapshot {
        GTGProgramSnapshot(id: id, exerciseId: exerciseId, exerciseName: exerciseName, repsPerSet: repsPerSet,
                           windowStart: windowStart, windowEnd: windowEnd, intervalMin: intervalMin,
                           weekdays: Set(weekdays))
    }

    /// Changes whenever anything that affects scheduling changes (used by `.onChange`).
    var scheduleSignature: String {
        "\(id.uuidString)|\(updatedAt.timeIntervalSince1970)|\(active)|\(deletedAt != nil)"
    }
}
