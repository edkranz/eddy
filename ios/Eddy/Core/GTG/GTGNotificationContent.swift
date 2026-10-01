import Foundation
import UserNotifications

struct GTGPromptProgram: Codable, Equatable, Sendable {
    let programId: UUID
    let exerciseId: String
    let exerciseName: String
    let reps: Int
}

enum GTGNotificationContent {
    static let categoryID = "GTG_PROMPT"
    static let doneActionID = "GTG_DONE"
    static let skipActionID = "GTG_SKIP"
    static let otherActionID = "GTG_OTHER"
    static let identifierPrefix = "gtg."
    static let retryIdentifierPrefix = "gtgretry."
    static let testIdentifierPrefix = "gtgtest."
    static let userInfoKey = "gtg_programs"
    static let threadID = "gtg"

    static func category() -> UNNotificationCategory {
        let done = UNNotificationAction(identifier: doneActionID, title: "Done", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let skip = UNNotificationAction(identifier: skipActionID, title: "Skip", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "forward"))
        let other = UNTextInputNotificationAction(identifier: otherActionID, title: "Other reps…", options: [],
                                                  icon: UNNotificationActionIcon(systemImageName: "number"),
                                                  textInputButtonTitle: "Log",
                                                  textInputPlaceholder: "Reps, e.g. 6 or 5,8")
        return UNNotificationCategory(identifier: categoryID, actions: [done, skip, other], intentIdentifiers: [],
                                      hiddenPreviewsBodyPlaceholder: "Grease the groove", options: [])
    }

    static func identifier(for date: Date) -> String {
        identifierPrefix + String(Int(date.timeIntervalSince1970))
    }

    static func body(for items: [GTGPromptProgram]) -> String {
        items.map { "\($0.exerciseName) × \($0.reps)" }.joined(separator: " · ")
    }

    static func content(for items: [GTGPromptProgram]) -> UNMutableNotificationContent? {
        guard !items.isEmpty, let data = try? JSONEncoder().encode(items),
              let json = String(data: data, encoding: .utf8) else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "Grease the groove"
        content.body = body(for: items)
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.threadIdentifier = threadID
        content.interruptionLevel = .active
        content.userInfo = [userInfoKey: json]
        return content
    }

    static func request(for prompt: GTGPrompt, programs: [UUID: GTGProgramSnapshot], timeZone: TimeZone) -> UNNotificationRequest? {
        let items = prompt.programIDs.compactMap { programs[$0] }.map {
            GTGPromptProgram(programId: $0.id, exerciseId: $0.exerciseId, exerciseName: $0.exerciseName, reps: $0.repsPerSet)
        }
        guard let content = content(for: items) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
                                                 from: prompt.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: identifier(for: prompt.fireDate), content: content, trigger: trigger)
    }

    /// Follow-up when "Other reps…" text could not be parsed; same actions, delivered after 1 s.
    static func retryRequest(programs items: [GTGPromptProgram], badText: String) -> UNNotificationRequest? {
        guard let content = content(for: items) else { return nil }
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
}
