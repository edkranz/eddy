import Foundation

struct GTGProgramDraft: Equatable {
    var exerciseId: String?
    var repsPerSet = 5
    var windowStartMinutes = 9 * 60
    var windowEndMinutes = 17 * 60
    var intervalMin = 60
    var weekdays: Set<Int> = [1, 2, 3, 4, 5]
    var active = true

    init() {}

    /// A new program prefilled with the user's defaults (`notifications.gtg.default_window`).
    init(window: NotificationPrefs.Window) {
        windowStartMinutes = NotificationScheduler.minutes(fromHHMM: window.start) ?? windowStartMinutes
        windowEndMinutes = NotificationScheduler.minutes(fromHHMM: window.end) ?? windowEndMinutes
        intervalMin = window.intervalMin
    }

    init(program: GTGProgram) {
        exerciseId = program.exerciseId
        repsPerSet = program.repsPerSet
        windowStartMinutes = NotificationScheduler.minutes(fromHHMM: program.windowStart) ?? 9 * 60
        windowEndMinutes = NotificationScheduler.minutes(fromHHMM: program.windowEnd) ?? 17 * 60
        intervalMin = program.intervalMin
        weekdays = Set(program.weekdays)
        active = program.active
    }

    var validationMessage: String? {
        if exerciseId == nil { return "Choose an exercise." }
        if !(1...100).contains(repsPerSet) { return "Reps per set must be 1–100." }
        if windowEndMinutes <= windowStartMinutes {
            return "End must be after start. Windows can't cross midnight."
        }
        if !(15...480).contains(intervalMin) { return "Interval must be 15–480 minutes." }
        if weekdays.isEmpty { return "Pick at least one day." }
        return nil
    }

    var promptsPerDay: Int {
        guard windowEndMinutes > windowStartMinutes, intervalMin > 0 else { return 0 }
        return (windowEndMinutes - windowStartMinutes) / intervalMin + 1
    }

    /// iOS keeps 64 pending notifications; Eddy schedules at most 56 GTG prompts over the scheduling horizon (72 h
    /// by default).
    var capacityWarning: String? { capacityWarning(horizonHours: 72) }

    func capacityWarning(horizonHours: Int) -> String? {
        let perDayBudget = NotificationScheduler.maxGTGRequests * 24 / max(24, horizonHours)
        guard promptsPerDay > perDayBudget else { return nil }
        return "Only \(perDayBudget) of \(promptsPerDay) daily prompts can be scheduled ahead. The rest are added when you open Eddy."
    }

    func apply(to program: GTGProgram) {
        guard let exerciseId else { return }
        program.exerciseId = exerciseId
        program.repsPerSet = repsPerSet
        program.windowStart = NotificationScheduler.hhmm(fromMinutes: windowStartMinutes)
        program.windowEnd = NotificationScheduler.hhmm(fromMinutes: windowEndMinutes)
        program.intervalMin = intervalMin
        program.weekdays = weekdays.sorted()
        program.active = active
        program.touch()
    }

    func makeProgram() -> GTGProgram? {
        guard validationMessage == nil, let exerciseId else { return nil }
        return GTGProgram(exerciseId: exerciseId, repsPerSet: repsPerSet,
                          windowStart: NotificationScheduler.hhmm(fromMinutes: windowStartMinutes),
                          windowEnd: NotificationScheduler.hhmm(fromMinutes: windowEndMinutes),
                          intervalMin: intervalMin, weekdays: weekdays.sorted(), active: active)
    }
}
