import Foundation
import UserNotifications

struct GTGPromptProgram: Codable, Equatable, Sendable {
    let programId: UUID
    let exerciseId: String
    let exerciseName: String
    let reps: Int
}

enum GTGNotificationContent {
    /// Still registered for prompts scheduled by older builds; new prompts use `categoryID(for:)`.
    static let categoryID = NotificationIdentifiers.gtgCategory
    static let multiCategoryID = NotificationIdentifiers.gtgCategory + ".multi"
    static let doneActionID = "GTG_DONE"
    static let skipActionID = "GTG_SKIP"
    static let otherActionID = "GTG_OTHER"
    static let snoozeActionID = "GTG_SNOOZE"
    static let identifierPrefix = NotificationIdentifiers.gtgPrompt
    static let retryIdentifierPrefix = NotificationIdentifiers.gtgRetry
    static let testIdentifierPrefix = NotificationIdentifiers.gtgTest
    static let snoozeIdentifierPrefix = NotificationIdentifiers.gtgSnooze
    static let userInfoKey = "gtg_programs"
    /// Notifications §9.3: the scheduled instant of the prompt, saved as `GTGSet.promptAt`.
    static let promptAtKey = "prompt_at"
    static let threadID = "gtg"
    /// Rep counts that get a "Done · N reps" category; larger counts use the plain "Done" category.
    static let repCategoryRange = 1...100

    /// Category for one prompt: `GTG_PROMPT.r5` reads "Done · 5 reps", `GTG_PROMPT.multi` "Done (both)".
    static func categoryID(for items: [GTGPromptProgram]) -> String {
        if items.count > 1 { return multiCategoryID }
        guard let reps = items.first?.reps, repCategoryRange.contains(reps) else { return categoryID }
        return "\(categoryID).r\(reps)"
    }

    /// Done · N reps, Other reps…, Snooze, Skip (all run in the background).
    static func category(id: String = categoryID, doneTitle: String = "Done", snoozeMin: Int = 15) -> UNNotificationCategory {
        let done = UNNotificationAction(identifier: doneActionID, title: doneTitle, options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let other = UNTextInputNotificationAction(identifier: otherActionID, title: "Other reps…", options: [],
                                                  icon: UNNotificationActionIcon(systemImageName: "number"),
                                                  textInputButtonTitle: "Log",
                                                  textInputPlaceholder: "Reps, e.g. 6 or 5,8")
        let snooze = UNNotificationAction(identifier: snoozeActionID, title: "Snooze \(snoozeMin) min", options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "clock"))
        let skip = UNNotificationAction(identifier: skipActionID, title: "Skip", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "forward"))
        return UNNotificationCategory(identifier: id, actions: [done, other, snooze, skip], intentIdentifiers: [],
                                      hiddenPreviewsBodyPlaceholder: "Grease the groove", options: [])
    }

    /// Every category the given programs' prompts can use, plus the legacy and merged ones. Registered again on
    /// each reschedule, so a changed rep count or snooze length shows up in the action titles.
    static func categories(repCounts: Set<Int>, snoozeMin: Int) -> Set<UNNotificationCategory> {
        var out: Set<UNNotificationCategory> = [
            category(snoozeMin: snoozeMin),
            category(id: multiCategoryID, doneTitle: "Done (both)", snoozeMin: snoozeMin),
        ]
        for reps in repCounts where repCategoryRange.contains(reps) {
            out.insert(category(id: "\(categoryID).r\(reps)", doneTitle: "Done · \(reps) \(reps == 1 ? "rep" : "reps")",
                                snoozeMin: snoozeMin))
        }
        return out
    }

    static func identifier(for date: Date) -> String {
        identifierPrefix + String(Int(date.timeIntervalSince1970))
    }

    static func body(for items: [GTGPromptProgram]) -> String {
        items.map { "\($0.exerciseName) × \($0.reps)" }.joined(separator: " · ")
    }

    /// "4 sets (20 reps) today"; nil before the first set of the day.
    static func progress(_ today: GTGDaySummary) -> String? {
        guard today.sets > 0 else { return nil }
        return "\(today.sets) \(today.sets == 1 ? "set" : "sets") (\(today.reps) reps) today"
    }

    /// Eddy's GTG prompt sound, or the iOS sound when Settings → Sounds is off on this iPhone. iOS's own notification
    /// sound switch for Eddy still decides whether either plays.
    static func promptSound(_ defaults: UserDefaults = .standard) -> UNNotificationSound {
        FeedbackSettings.soundsEnabled(defaults) ? EddySound.gtgPrompt.notificationSound : .default
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static func content(for items: [GTGPromptProgram], progress: String? = nil, promptAt: Date? = nil) -> UNMutableNotificationContent? {
        // Sorted keys: the same prompt always encodes to the same string, so a reschedule sees it unchanged.
        guard !items.isEmpty, let data = try? Self.encoder.encode(items),
              let json = String(data: data, encoding: .utf8) else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Grease the groove"
        content.body = [body(for: items), progress].compactMap { $0 }.joined(separator: " · ")
        content.sound = promptSound()
        content.categoryIdentifier = categoryID(for: items)
        // The thread groups the stack of prompts (iOS 15+ ignores `summaryArgument`).
        content.threadIdentifier = threadID
        content.interruptionLevel = .active
        var info: [String: Any] = [userInfoKey: json]
        if let promptAt { info[promptAtKey] = ISO8601.string(from: promptAt) }
        content.userInfo = info
        return content
    }

    /// `progress`: today's totals per program, only passed for prompts on today's local date (§9.1: a prompt for a
    /// later day has no count). Shown for single-program prompts.
    static func request(for prompt: GTGPrompt, programs: [UUID: GTGProgramSnapshot], now: Date,
                        progress: [UUID: GTGDaySummary] = [:]) -> UNNotificationRequest? {
        let items = prompt.programIDs.compactMap { programs[$0] }.map {
            GTGPromptProgram(programId: $0.id, exerciseId: $0.exerciseId, exerciseName: $0.exerciseName, reps: $0.repsPerSet)
        }
        let line = items.count == 1 ? progress[items[0].programId].flatMap(Self.progress) : nil
        guard let content = content(for: items, progress: line, promptAt: prompt.fireDate) else { return nil }
        return UNNotificationRequest(identifier: identifier(for: prompt.fireDate), content: content,
                                     trigger: trigger(at: prompt.fireDate, now: now))
    }

    /// Fires at `date` by elapsed time, not by wall clock: prompts are spaced in elapsed time, and a calendar trigger
    /// for the second 02:30 of a fall-back night fires at the first. Every reschedule rebuilds it from `now`.
    static func trigger(at date: Date, now: Date) -> UNTimeIntervalNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
    }

    /// Notifications §9.2: the same programs again at `fireDate`. Logs nothing by itself; answering it logs with
    /// the original prompt's `prompt_at`, so two devices still keep one row.
    static func snoozeRequest(programs items: [GTGPromptProgram], promptAt: Date?, fireDate: Date, now: Date) -> UNNotificationRequest? {
        guard let content = content(for: items, promptAt: promptAt) else { return nil }
        content.title = "Grease the groove (snoozed)"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fireDate.timeIntervalSince(now)), repeats: false)
        return UNNotificationRequest(identifier: snoozeIdentifierPrefix + String(Int(fireDate.timeIntervalSince1970)),
                                     content: content, trigger: trigger)
    }

    /// Follow-up when "Other reps…" text could not be parsed; same actions, delivered after 1 s.
    static func retryRequest(programs items: [GTGPromptProgram], badText: String, promptAt: Date? = nil) -> UNNotificationRequest? {
        guard let content = content(for: items, promptAt: promptAt) else { return nil }
        content.title = "Couldn't log that"
        content.body = "“\(badText)” isn't a rep count. Reply with a number like 6, or one per exercise like 5,8. "
            + body(for: items)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        return UNNotificationRequest(identifier: retryIdentifierPrefix + UUID().uuidString, content: content, trigger: trigger)
    }

    static func programs(from userInfo: [AnyHashable: Any]) -> [GTGPromptProgram]? {
        guard let json = userInfo[userInfoKey] as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([GTGPromptProgram].self, from: data)
    }

    static func promptAt(from userInfo: [AnyHashable: Any]) -> Date? {
        (userInfo[promptAtKey] as? String).flatMap(ISO8601.date(from:))
    }
}
