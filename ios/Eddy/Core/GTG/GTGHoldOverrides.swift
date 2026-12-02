import Foundation

/// "Ignore hold today" (issue #63): the athlete lets a GTG program prompt through the hold before a planned session,
/// for the rest of the local day. Kept on the device (a day-long choice, no sync); the stored day expires by itself.
enum GTGHoldOverrides {
    static func key(_ programId: UUID) -> String { "eddy.gtg.holdIgnoredDay.\(programId.uuidString.lowercased())" }

    /// Ignore the program's session holds for the local day `day` (YYYY-MM-DD).
    static func ignore(_ programId: UUID, day: String, defaults: UserDefaults = .standard) {
        defaults.set(day, forKey: key(programId))
    }

    /// Whether the program's holds are ignored on local day `day`.
    static func isIgnored(_ programId: UUID, day: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: key(programId)) == day
    }

    /// Per program ignored today, the start of the next local day: holds starting before it are dropped.
    static func ignoredUntil(programIds: [UUID], now: Date, timeZone: TimeZone,
                             defaults: UserDefaults = .standard) -> [UUID: Date] {
        let today = DayKey.string(now, timeZone: timeZone)
        guard let end = PlanTime.localDay(TodayPlanner.addDays(today, 1), timeZone: timeZone) else { return [:] }
        return Dictionary(uniqueKeysWithValues: programIds.filter { isIgnored($0, day: today, defaults: defaults) }.map { ($0, end) })
    }
}
