import Foundation
import UserNotifications

/// A timed planned workout as the hold planner sees it.
struct GTGHoldPlan: Equatable, Sendable {
    let id: UUID
    let name: String
    /// Local date, YYYY-MM-DD.
    let date: String
    /// Local "HH:MM"; untimed plans never cause a hold.
    let startTime: String
    /// Exercises of the main blocks that have a working set (the server's gtg_fatigue rule uses the same filter).
    let mainExerciseIds: [String]
    /// Exercise ids of the plan's stored `gtg_fatigue` warnings.
    let fatigueExerciseIds: Set<String>
}

extension PlannedWorkout {
    /// The hold planner's view of this plan, or nil when it is not `planned`, has no start time or is not a strength
    /// session (rest-and-run spec §5: runs hold nothing; running isn't in the GTG muscle set).
    var holdPlan: GTGHoldPlan? {
        guard statusValue == .planned, kindValue == .strength, let startTime else { return nil }
        let main = (templateDoc?.blocks ?? []).filter { $0.kind == .main }
            .flatMap { $0.items.filter { $0.sets.contains { $0.type != .warmup } }.map(\.exerciseId) }
        let fatigue = Set(warnings.filter { $0.code == "gtg_fatigue" }.compactMap(\.exerciseId))
        return GTGHoldPlan(id: id, name: name, date: date, startTime: startTime, mainExerciseIds: main,
                           fatigueExerciseIds: fatigue)
    }
}

/// One program held before one planned session.
struct GTGHold: Equatable, Sendable {
    let programId: UUID
    let planId: UUID
    let planName: String
    let startsAt: Date
    let interval: DateInterval
    /// Primary muscles the program's exercise shares with the session.
    let muscleIds: [String]
    /// The plan's gtg_fatigue warning names this program's exercise, so the hold starts at the start of the day.
    let allDay: Bool
}

/// Holds GTG prompts before timed planned sessions that train the same muscles (notifications spec §9.5). Pure; runs
/// inside the GTG reschedule on the device. The server computes no hold windows.
enum GTGHoldPlanner {
    /// Every timing comes from the synced notification settings (`notifications.gtg`); the defaults are theirs.
    struct Settings: Equatable, Sendable {
        var leadHours: Int
        var resumeAfterHours: Int
        var fatigueHoldsAllDay: Bool
        /// How far ahead prompts are scheduled (`horizon_h`): plans that far out can already hold one.
        var horizonHours: Int

        init(leadHours: Int = NotificationPrefs.defaults.gtgPauseLeadH,
             resumeAfterHours: Int = NotificationPrefs.defaults.gtgResumeAfterH,
             fatigueHoldsAllDay: Bool = NotificationPrefs.defaults.gtgFatigueHoldAllDay,
             horizonHours: Int = NotificationPrefs.defaults.gtgHorizonH) {
            self.leadHours = leadHours
            self.resumeAfterHours = resumeAfterHours
            self.fatigueHoldsAllDay = fatigueHoldsAllDay
            self.horizonHours = horizonHours
        }

        init(_ prefs: NotificationPrefs) {
            self.init(leadHours: prefs.gtgPauseLeadH, resumeAfterHours: prefs.gtgResumeAfterH,
                      fatigueHoldsAllDay: prefs.gtgFatigueHoldAllDay, horizonHours: prefs.gtgHorizonH)
        }

        /// Plans from yesterday (a late session's resume can cross midnight) to today + this many days can hold
        /// prompts: the prompt horizon reaches local day ⌈horizon / 24⌉, and a session early the day after can hold
        /// from the evening before.
        var lookaheadDays: Int { (max(0, horizonHours) + 23) / 24 + 1 }
    }

    /// `primaryMuscles`: exercise id → its primary muscle ids (`Exercise.primaryMuscleIds`).
    static func holds(plans: [GTGHoldPlan], programs: [GTGProgramSnapshot], primaryMuscles: [String: Set<String>],
                      settings: Settings, now: Date, timeZone: TimeZone) -> [GTGHold] {
        let today = TodayPlanner.localDateString(now, timeZone: timeZone)
        let first = TodayPlanner.addDays(today, -1)
        let last = TodayPlanner.addDays(today, settings.lookaheadDays)
        var out: [GTGHold] = []
        for plan in plans where plan.date >= first && plan.date <= last {
            guard let start = PlanTime.instant(date: plan.date, startTime: plan.startTime, timeZone: timeZone) else { continue }
            let sessionMuscles = plan.mainExerciseIds.reduce(into: Set<String>()) { $0.formUnion(primaryMuscles[$1] ?? []) }
            guard !sessionMuscles.isEmpty else { continue }
            let end = start.addingTimeInterval(Double(settings.resumeAfterHours) * 3600)
            guard end > now else { continue }
            for program in programs {
                let shared = (primaryMuscles[program.exerciseId] ?? []).intersection(sessionMuscles)
                guard !shared.isEmpty else { continue }
                let allDay = settings.fatigueHoldsAllDay && plan.fatigueExerciseIds.contains(program.exerciseId)
                var from = start.addingTimeInterval(-Double(settings.leadHours) * 3600)
                if allDay, let dayStart = PlanTime.localDay(plan.date, timeZone: timeZone) { from = min(from, dayStart) }
                guard end > from else { continue }
                out.append(GTGHold(programId: program.id, planId: plan.id, planName: plan.name, startsAt: start,
                                   interval: DateInterval(start: from, end: end), muscleIds: shared.sorted(), allDay: allDay))
            }
        }
        return out.sorted { ($0.interval.start, $0.programId.uuidString) < ($1.interval.start, $1.programId.uuidString) }
    }

    /// Each program's hold intervals, overlapping ones merged.
    static func windows(_ holds: [GTGHold]) -> [UUID: [DateInterval]] {
        var out: [UUID: [DateInterval]] = [:]
        for (programId, list) in Dictionary(grouping: holds, by: \.programId) {
            var merged: [DateInterval] = []
            for interval in list.map(\.interval).sorted(by: { $0.start < $1.start }) {
                if let lastInterval = merged.last, interval.start <= lastInterval.end {
                    merged[merged.count - 1] = DateInterval(start: lastInterval.start, end: max(lastInterval.end, interval.end))
                } else {
                    merged.append(interval)
                }
            }
            out[programId] = merged
        }
        return out
    }

    /// The hold covering `now` for the program, else its next one (for the Today card and the GTG Live Activity).
    static func relevant(_ holds: [GTGHold], programId: UUID?, now: Date) -> GTGHold? {
        holds.filter { (programId == nil || $0.programId == programId) && $0.interval.end > now }
            .min { $0.interval.start < $1.interval.start }
    }

    /// "Held 13:30–19:30 · Pull day at 17:30 (same muscles: lats)".
    static func describe(_ hold: GTGHold, muscleNames: [String: String], timeZone: TimeZone) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        let muscles = hold.muscleIds.map { muscleNames[$0] ?? $0 }.joined(separator: ", ")
        return "Held \(hold.interval.start.formatted(style))–\(hold.interval.end.formatted(style)) · "
            + "\(hold.planName) at \(hold.startsAt.formatted(style)) (same muscles: \(muscles))"
    }

    // MARK: Hold notes (opt-in, notifications.gtg.notify_pauses)

    /// One passive note per held plan, sent when its hold starts.
    static func noteRequests(_ holds: [GTGHold], muscleNames: [String: String], now: Date, timeZone: TimeZone,
                             limit: Int) -> [UNNotificationRequest] {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
        let byPlan = Dictionary(grouping: holds, by: \.planId)
        let notes: [(Date, UNNotificationRequest)] = byPlan.values.compactMap { list in
            guard let first = list.min(by: { $0.interval.start < $1.interval.start }),
                  let until = list.map(\.interval.end).max(), first.interval.start > now else { return nil }
            let muscles = Set(list.flatMap(\.muscleIds)).sorted().map { muscleNames[$0] ?? $0 }.joined(separator: ", ")
            let content = UNMutableNotificationContent()
            content.title = "GTG held until \(until.formatted(style))"
            content.body = "\(first.planName) at \(first.startsAt.formatted(style)) trains your \(muscles). Prompts resume after it."
            content.threadIdentifier = GTGNotificationContent.threadID
            content.interruptionLevel = .passive
            // Names its instant, so a reschedule can keep it pending when nothing changed (`PendingRequestDiff`).
            content.userInfo = [PendingRequestDiff.fireAtKey: ISO8601.string(from: first.interval.start)]
            let trigger = GTGNotificationContent.trigger(at: first.interval.start, now: now)
            return (first.interval.start, UNNotificationRequest(identifier: NotificationIdentifiers.gtgHold + first.planId.wireString,
                                                                content: content, trigger: trigger))
        }
        return notes.sorted { $0.0 < $1.0 }.prefix(max(0, limit)).map { $0.1 }
    }
}
