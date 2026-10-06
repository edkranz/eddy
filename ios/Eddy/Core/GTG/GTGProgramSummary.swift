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
}
