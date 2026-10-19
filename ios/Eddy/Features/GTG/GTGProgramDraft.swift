import Foundation

struct GTGProgramDraft: Equatable {
    var exerciseId: String?
    var repsPerSet = 5
    var windowStartMinutes = 9 * 60
    var windowEndMinutes = 17 * 60
    var intervalMin = 60 {
        // fit_window's minimum never exceeds the interval (the schedule would use the interval anyway).
        didSet { minSpacingMin = minSpacingBounds.clamp(minSpacingMin) }
    }
    var weekdays: Set<Int> = [1, 2, 3, 4, 5]
    var active = true
    /// Notifications §9.8: rest-based by default.
    var scheduleMode: GTGScheduleMode = .rest
    var minSpacingMin = GTGSchedule.defaultMinSpacingMin
    /// Spec §6: days between max tests.
    var maxTestIntervalDays = GTGMath.defaultMaxTestIntervalDays

    init() {}

    /// A new program prefilled with the user's defaults (`notifications.gtg.default_window`).
    init(window: NotificationPrefs.Window) {
        windowStartMinutes = NotificationScheduler.minutes(fromHHMM: window.start) ?? windowStartMinutes
        windowEndMinutes = NotificationScheduler.minutes(fromHHMM: window.end) ?? windowEndMinutes
        intervalMin = window.intervalMin
        minSpacingMin = minSpacingBounds.clamp(minSpacingMin)
    }

    init(program: GTGProgram) {
        exerciseId = program.exerciseId
        repsPerSet = program.repsPerSet
        windowStartMinutes = NotificationScheduler.minutes(fromHHMM: program.windowStart) ?? 9 * 60
        windowEndMinutes = NotificationScheduler.minutes(fromHHMM: program.windowEnd) ?? 17 * 60
        intervalMin = program.intervalMin
        weekdays = Set(program.weekdays)
        active = program.active
        scheduleMode = program.scheduleModeValue
        minSpacingMin = minSpacingBounds.clamp(GTGSchedule.clampedMinSpacing(program.minSpacingMin))
        maxTestIntervalDays = GTGMath.clampedMaxTestInterval(program.maxTestIntervalDays)
    }

    var validationMessage: String? {
        if exerciseId == nil { return "Choose an exercise." }
        if !(1...100).contains(repsPerSet) { return "Reps per set must be 1–100." }
        if windowEndMinutes <= windowStartMinutes {
            return "End must be after start. Windows can't cross midnight."
        }
        if !(15...480).contains(intervalMin) { return "Interval must be 15–480 minutes." }
        if weekdays.isEmpty { return "Pick at least one day." }
        if !GTGSchedule.minSpacingRange.contains(minSpacingMin) { return "Minimum spacing must be 10–240 minutes." }
        if !GTGMath.maxTestIntervalRange.contains(maxTestIntervalDays) { return "Max test interval must be 7–60 days." }
        return nil
    }

    /// The fit-the-window minimum the schedule uses: never more than the interval.
    var effectiveMinSpacing: Int { min(minSpacingMin, intervalMin) }

    /// The stepper's range: 10 minutes up to the interval.
    var minSpacingBounds: ClosedRange<Int> {
        GTGSchedule.minSpacingRange.lowerBound...max(GTGSchedule.minSpacingRange.lowerBound,
                                                       min(intervalMin, GTGSchedule.minSpacingRange.upperBound))
    }

    /// The Schedule section's footer for the chosen mode.
    var scheduleExplainer: String {
        switch scheduleMode {
        case .rest:
            return "Log a set late or early and the next prompt still comes \(intervalMin) min after it. "
                + "The first prompt of the day is at the window start."
        case .fitWindow:
            return "After each set, the \(promptsPerDay) sets of the day are re-spaced evenly to the window end, "
                + "never closer than \(effectiveMinSpacing) min. If they no longer fit, you get fewer."
        }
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
        program.scheduleMode = scheduleMode.rawValue
        program.minSpacingMin = minSpacingMin
        program.maxTestIntervalDays = maxTestIntervalDays
        program.touch()
    }

    func makeProgram() -> GTGProgram? {
        guard validationMessage == nil, let exerciseId else { return nil }
        return GTGProgram(exerciseId: exerciseId, repsPerSet: repsPerSet,
                          windowStart: NotificationScheduler.hhmm(fromMinutes: windowStartMinutes),
                          windowEnd: NotificationScheduler.hhmm(fromMinutes: windowEndMinutes),
                          intervalMin: intervalMin, weekdays: weekdays.sorted(), active: active,
                          scheduleMode: scheduleMode, minSpacingMin: minSpacingMin, maxTestIntervalDays: maxTestIntervalDays)
    }
}

private extension ClosedRange where Bound == Int {
    func clamp(_ value: Int) -> Int { Swift.min(Swift.max(value, lowerBound), upperBound) }
}
