import Foundation

/// Short text for a GTG program's row and detail screen.
enum GTGProgramSummary {
    private static let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    /// ISO weekdays (1 = Monday): "Weekdays", "Weekends", "Every day" or "Mon Wed Fri".
    static func days(_ weekdays: Set<Int>) -> String {
        let valid = weekdays.filter { (1...7).contains($0) }
        switch valid {
        case [1, 2, 3, 4, 5]: return "Weekdays"
        case [6, 7]: return "Weekends"
        case Set(1...7): return "Every day"
        default: return valid.sorted().map { dayNames[$0 - 1] }.joined(separator: " ")
        }
    }

    /// "5 reps · 09:00–17:00"
    static func repsAndWindow(_ program: GTGProgramSnapshot) -> String {
        "\(program.repsPerSet) reps · \(program.windowStart)–\(program.windowEnd)"
    }

    /// "5 reps · 09:00–17:00 · Weekdays"
    static func schedule(_ program: GTGProgramSnapshot) -> String {
        "\(repsAndWindow(program)) · \(days(program.weekdays))"
    }

    /// "5 reps · 09:00–17:00 every 60 min · Weekdays"
    static func detail(_ program: GTGProgramSnapshot) -> String {
        "\(program.repsPerSet) reps · \(program.windowStart)–\(program.windowEnd) every \(program.intervalMin) min · "
            + days(program.weekdays)
    }

    /// "2 sets · 10 reps today"
    static func today(_ day: GTGDaySummary) -> String {
        "\(day.sets) \(day.sets == 1 ? "set" : "sets") · \(day.reps) \(day.reps == 1 ? "rep" : "reps") today"
    }

    // MARK: Schedule mode (notifications §9.8)

    /// Prompts a day by the window and interval (a DST day can have one fewer).
    static func promptsPerDay(_ program: GTGProgramSnapshot) -> Int {
        guard let start = NotificationScheduler.minutes(fromHHMM: program.windowStart),
              let end = NotificationScheduler.minutes(fromHHMM: program.windowEnd),
              end > start, program.intervalMin > 0 else { return 0 }
        return (end - start) / program.intervalMin + 1
    }

    static func modeTitle(_ mode: GTGScheduleMode) -> String {
        switch mode {
        case .rest: return "Rest-based"
        case .fitWindow: return "Fit the window"
        }
    }

    /// The editor's line under each choice.
    static func modeChoice(_ mode: GTGScheduleMode, promptsPerDay: Int) -> String {
        switch mode {
        case .rest: return "Next prompt one interval after your last set"
        case .fitWindow: return "Re-space to get all \(promptsPerDay) sets in"
        }
    }

    /// The program screen's quiet line: "Rest-based · next prompt 60 min after your last set" or
    /// "Fit the window · 9 sets a day, at least 30 min apart".
    static func mode(_ program: GTGProgramSnapshot, setsPerDay: Int) -> String {
        switch program.scheduleMode {
        case .rest:
            return "\(modeTitle(.rest)) · next prompt \(program.intervalMin) min after your last set"
        case .fitWindow:
            return "\(modeTitle(.fitWindow)) · \(setsPerDay) \(setsPerDay == 1 ? "set" : "sets") a day, "
                + "at least \(GTGSchedule.effectiveMinSpacing(program)) min apart"
        }
    }

    /// fit_window, when the sets left no longer fit: "2 sets won't fit before 17:00 at 30 min apart". Nil otherwise.
    static func shortNote(_ program: GTGProgramSnapshot, schedule: GTGDaySchedule) -> String? {
        guard program.scheduleMode == .fitWindow, schedule.short > 0 else { return nil }
        let n = schedule.short
        return "\(n) \(n == 1 ? "set won't" : "sets won't") fit before \(program.windowEnd) at "
            + "\(GTGSchedule.effectiveMinSpacing(program)) min apart"
    }
}
