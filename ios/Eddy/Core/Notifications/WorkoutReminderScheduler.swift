import Foundation
import UserNotifications

/// A planned workout as the reminder scheduler sees it (value type, so the scheduler stays pure).
struct ReminderPlan: Equatable, Sendable {
    let id: UUID
    let name: String
    /// Local date, YYYY-MM-DD.
    let date: String
    let status: PlannedWorkoutStatus
    let startTime: String?
    let remindBeforeMin: Int?
    let variantGroup: String?
    let rationale: String?
    let exerciseCount: Int
    let setCount: Int
    let profileName: String?
    /// Strength, run or rest; nil for a kind this build doesn't know (it reminds and announces nothing).
    var kind: PlanKind? = .strength
    /// A run's targets (runs only).
    var run: RunDoc? = nil
    /// A rest day's note (rest days only).
    var restNote: String? = nil
    /// Distances in run copy.
    var units: UnitSystem = .metric
    /// Exercises with a set the coach marked as a max test (`TemplateSet.maxTest`): the weekend max-test reminder is
    /// skipped for them.
    var maxTestExerciseIds: Set<String> = []
    /// Exercises whose item note says "Max test" (how the coach schedules a GTG program's test).
    var maxTestNotedExerciseIds: Set<String> = []

    /// The session in notification copy: the plan's name, "Easy run 8 km" for a run, "Rest day" for a rest day.
    var headline: String {
        switch kind {
        case .run:
            let title = run?.title ?? "Run"
            guard let km = run?.distanceKm else { return title }
            return "\(title) \(RunFormat.targetDistance(km, units: units))"
        case .rest: return "Rest day"
        case .strength, nil: return name
        }
    }
}

extension PlannedWorkout {
    func reminderPlan(profileName: String?, units: UnitSystem = .metric) -> ReminderPlan {
        let items = templateDoc?.allItems ?? []
        let maxTested = items.filter { $0.sets.contains { $0.maxTest == true } }
        return ReminderPlan(id: id, name: name, date: date, status: statusValue, startTime: startTime,
                            remindBeforeMin: remindBeforeMin, variantGroup: variantGroup, rationale: rationale,
                            exerciseCount: items.count, setCount: items.reduce(0) { $0 + $1.sets.count },
                            profileName: profileName, kind: kindValue, run: runDoc, restNote: restDoc?.trimmedNote,
                            units: units, maxTestExerciseIds: Set(maxTested.map(\.exerciseId)),
                            maxTestNotedExerciseIds: Set(items.filter { $0.notes?.localizedCaseInsensitiveContains("max test") == true }
                                .map(\.exerciseId)))
    }
}

/// Plans that share a `variant_group` on one date are one session in several versions (one per equipment profile).
enum PlanVariantGroups {
    /// "date|group", or nil for a plan outside any group.
    static func key(date: String, group: String?) -> String? {
        group.map { "\(date)|\($0)" }
    }

    /// Groups in which a variant was started or done: the session is happening, so the remaining variants get no
    /// reminder and hold no GTG prompts.
    static func settledKeys(_ plans: [(date: String, group: String?, status: PlannedWorkoutStatus)]) -> Set<String> {
        Set(plans.filter { $0.status == .started || $0.status == .done }.compactMap { key(date: $0.date, group: $0.group) })
    }
}

/// One workout reminder to schedule.
struct ReminderRequest: Equatable, Sendable {
    let identifier: String
    let fireDate: Date
    let startsAt: Date
    let title: String
    let body: String
    /// The plan, or every planned variant of the group (Skip today skips them all; Start opens Today to pick).
    let planIds: [UUID]
    let isVariantGroup: Bool
    /// Fires on an earlier local date than the plan's, so it offers no Start.
    var isDayBefore = false
    /// A planned run: there is nothing to start in Eddy, so it offers no Start either (In N min and Skip).
    var isRun = false

    /// The reminder offers only "In N min" and "Skip" (the day-before category).
    var offersNoStart: Bool { isDayBefore || isRun }
}

/// Workout reminders from each plan's own `start_time` and `remind_before_min` (notifications spec §6.7). Pure.
/// No time or no reminder means no notification: there is no fallback training time.
enum WorkoutReminderScheduler {
    /// Plans from today to today + this many days are considered.
    static let lookaheadDays = 3

    static func requests(plans: [ReminderPlan], now: Date, timeZone: TimeZone) -> [ReminderRequest] {
        let today = DayKey.string(now, timeZone: timeZone)
        let last = TodayPlanner.addDays(today, lookaheadDays)
        // Once one variant of a group is started or done, the session is happening: the other variants remind nothing.
        let settled = PlanVariantGroups.settledKeys(plans.map { ($0.date, $0.variantGroup, $0.status) })
        // Rest days remind nothing (rest-and-run spec §5), nor does a kind this build doesn't know.
        let live = plans.filter {
            $0.status == .planned && ($0.kind == .strength || $0.kind == .run) && $0.date >= today && $0.date <= last
                && !settled.contains(PlanVariantGroups.key(date: $0.date, group: $0.variantGroup) ?? "")
        }

        // Variant groups: every planned plan of the same date and group shares one reminder.
        var groups: [String: [ReminderPlan]] = [:]
        var singles: [ReminderPlan] = []
        for plan in live {
            if let key = PlanVariantGroups.key(date: plan.date, group: plan.variantGroup) {
                groups[key, default: []].append(plan)
            } else {
                singles.append(plan)
            }
        }
        for (key, members) in groups where members.count == 1 {
            singles.append(members[0])
            groups[key] = nil
        }

        var out: [ReminderRequest] = []
        for plan in singles {
            guard let timing = timing(of: plan, timeZone: timeZone), timing.fire > now else { continue }
            out.append(ReminderRequest(
                identifier: NotificationIdentifiers.planReminder + plan.id.wireString,
                fireDate: timing.fire, startsAt: timing.start,
                title: title(name: plan.headline, plan: plan, fire: timing.fire, timeZone: timeZone),
                body: body(for: plan), planIds: [plan.id], isVariantGroup: false,
                isDayBefore: isDayBefore(timing.fire, date: plan.date, timeZone: timeZone),
                isRun: plan.kind == .run))
        }
        for members in groups.values {
            let timed = members.compactMap { plan in timing(of: plan, timeZone: timeZone).map { (plan, $0) } }
            guard let first = timed.min(by: { $0.1.fire < $1.1.fire }), first.1.fire > now,
                  let group = first.0.variantGroup else { continue }
            let options = members.map { plan in plan.profileName.map { "\(plan.name) (\($0))" } ?? plan.name }
            let isTomorrow = isDayBefore(first.1.fire, date: first.0.date, timeZone: timeZone)
            let time = PlanTime.display(first.0.startTime ?? "")
            out.append(ReminderRequest(
                // The date keeps a group label reused on another day from replacing this reminder.
                identifier: NotificationIdentifiers.planReminder + "\(first.0.date).\(group)",
                fireDate: first.1.fire, startsAt: first.1.start,
                title: isTomorrow ? "Tomorrow's session at \(time)" : "Today's session at \(time)",
                body: "\(orList(options)): open Eddy to pick.",
                planIds: members.map(\.id), isVariantGroup: true, isDayBefore: isTomorrow))
        }
        return out.sorted { $0.fireDate < $1.fireDate }
    }

    /// Start and reminder instants, or nil when the plan has no time or no reminder.
    static func timing(of plan: ReminderPlan, timeZone: TimeZone) -> (start: Date, fire: Date)? {
        guard let startTime = plan.startTime, let minutes = plan.remindBeforeMin,
              let start = PlanTime.instant(date: plan.date, startTime: startTime, timeZone: timeZone) else { return nil }
        return (start, start.addingTimeInterval(-Double(minutes) * 60))
    }

    static func title(name: String, plan: ReminderPlan, fire: Date, timeZone: TimeZone) -> String {
        let time = PlanTime.display(plan.startTime ?? "")
        if plan.remindBeforeMin == 0 { return "\(name) starts now" }
        if isDayBefore(fire, date: plan.date, timeZone: timeZone) { return "Tomorrow: \(name) at \(time)" }
        return "\(name) at \(time)"
    }

    /// The plan's rationale, else "6 exercises · 18 sets" (a run: "8 km · 45 min · 5:15–5:30/km", else its
    /// description).
    static func body(for plan: ReminderPlan) -> String {
        if let rationale = plan.rationale?.trimmingCharacters(in: .whitespacesAndNewlines), !rationale.isEmpty { return rationale }
        if plan.kind == .run {
            let description = plan.run?.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return plan.run.flatMap { RunFormat.targets($0, units: plan.units) } ?? (description.isEmpty ? "Planned run" : description)
        }
        let exercises = plan.exerciseCount == 1 ? "1 exercise" : "\(plan.exerciseCount) exercises"
        let sets = plan.setCount == 1 ? "1 set" : "\(plan.setCount) sets"
        return "\(exercises) · \(sets)"
    }

    /// "A or B", "A, B or C".
    static func orList(_ items: [String]) -> String {
        guard items.count > 2, let last = items.last else { return items.joined(separator: " or ") }
        return items.dropLast().joined(separator: ", ") + " or " + last
    }

    private static func isDayBefore(_ fire: Date, date: String, timeZone: TimeZone) -> Bool {
        DayKey.string(fire, timeZone: timeZone) < date
    }

    // MARK: Notification content

    static let startActionID = "PLAN_START"
    static let snoozeActionID = "PLAN_SNOOZE"
    static let skipActionID = "PLAN_SKIP"
    static let planIdsKey = "plan_ids"
    static let variantKey = "is_variant_group"

    /// Both reminder categories: the same day's (Start, In N min, Skip today) and the day before's.
    static func categories(snoozeMin: Int) -> Set<UNNotificationCategory> {
        [category(snoozeMin: snoozeMin), dayBeforeCategory(snoozeMin: snoozeMin)]
    }

    static func category(snoozeMin: Int) -> UNNotificationCategory {
        let start = UNNotificationAction(identifier: startActionID, title: "Start", options: [.foreground],
                                         icon: UNNotificationActionIcon(systemImageName: "play.fill"))
        return UNNotificationCategory(identifier: NotificationIdentifiers.planReminderCategory,
                                      actions: [start, snoozeAction(snoozeMin), skipAction(title: "Skip today")],
                                      intentIdentifiers: [], options: [])
    }

    /// A reminder the day before its plan: Start would start tomorrow's session now, so it only snoozes or skips. A
    /// planned run's reminder uses it too: a run has nothing to start in Eddy.
    static func dayBeforeCategory(snoozeMin: Int) -> UNNotificationCategory {
        UNNotificationCategory(identifier: NotificationIdentifiers.planReminderDayBeforeCategory,
                               actions: [snoozeAction(snoozeMin), skipAction(title: "Skip")], intentIdentifiers: [], options: [])
    }

    private static func snoozeAction(_ snoozeMin: Int) -> UNNotificationAction {
        UNNotificationAction(identifier: snoozeActionID, title: "In \(snoozeMin) min", options: [],
                             icon: UNNotificationActionIcon(systemImageName: "clock"))
    }

    private static func skipAction(title: String) -> UNNotificationAction {
        UNNotificationAction(identifier: skipActionID, title: title, options: [.destructive],
                             icon: UNNotificationActionIcon(systemImageName: "forward"))
    }

    static func content(for request: ReminderRequest) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.sound = .default
        content.categoryIdentifier = request.offersNoStart
            ? NotificationIdentifiers.planReminderDayBeforeCategory : NotificationIdentifiers.planReminderCategory
        content.threadIdentifier = "plan"
        content.interruptionLevel = .active
        content.userInfo = [planIdsKey: request.planIds.map(\.wireString), variantKey: request.isVariantGroup]
        return content
    }

    static func notificationRequest(for request: ReminderRequest, timeZone: TimeZone) -> UNNotificationRequest {
        UNNotificationRequest(identifier: request.identifier, content: content(for: request),
                              trigger: calendarTrigger(at: request.fireDate, timeZone: timeZone))
    }

    /// "In N min": a one-off copy of the reminder.
    static func snoozeRequest(from content: UNNotificationContent, identifier: String, minutes: Int) -> UNNotificationRequest {
        let copy = (content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        let base = identifier.hasSuffix(NotificationIdentifiers.planReminderSnoozeSuffix)
            ? identifier : identifier + NotificationIdentifiers.planReminderSnoozeSuffix
        return UNNotificationRequest(identifier: base, content: copy,
                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(minutes) * 60, repeats: false))
    }

    static func planIds(from userInfo: [AnyHashable: Any]) -> [UUID] {
        ((userInfo[planIdsKey] as? [String]) ?? []).compactMap(UUID.init(uuidString:))
    }

    static func calendarTrigger(at date: Date, timeZone: TimeZone) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }
}
