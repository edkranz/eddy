import Foundation
import SwiftData
import UserNotifications

struct GTGScheduleInput {
    let programs: [GTGProgramSnapshot]
    let timeZone: TimeZone
    /// Start of the newest unfinished app workout (live or guided), if any.
    let activeWorkoutStartedAt: Date?

    static func load(from context: ModelContext) throws -> GTGScheduleInput {
        let programs = try context.fetch(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.createdAt)]))
        let ids = programs.map(\.exerciseId)
        let exercises = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { ids.contains($0.id) }))
        let names = Dictionary(exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let timeZone = try context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.deletedAt == nil })).first
            .flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        var open = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt == nil && $0.deletedAt == nil && $0.source == "app" },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        open.fetchLimit = 1
        let started = try context.fetch(open).first?.startedAt
        return GTGScheduleInput(
            programs: programs.map { $0.snapshot(exerciseName: names[$0.exerciseId] ?? $0.exerciseId) },
            timeZone: timeZone,
            activeWorkoutStartedAt: started)
    }
}

/// The parts of `UNUserNotificationCenter` the GTG service uses (a fake in tests).
@MainActor
protocol GTGNotificationCenter: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func pendingRequests() async -> [UNNotificationRequest]
    func deliveredIdentifiers() async -> [String]
    func add(_ request: UNNotificationRequest) async
    func removePending(_ ids: [String])
    func removeDelivered(_ ids: [String])
    func categories() async -> Set<UNNotificationCategory>
    func setCategories(_ categories: Set<UNNotificationCategory>)
}

@MainActor
final class SystemGTGNotificationCenter: GTGNotificationCenter {
    private var center: UNUserNotificationCenter { .current() }

    func authorizationStatus() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }
    func pendingRequests() async -> [UNNotificationRequest] { await center.pendingNotificationRequests() }
    func deliveredIdentifiers() async -> [String] { await center.deliveredNotifications().map(\.request.identifier) }
    func add(_ request: UNNotificationRequest) async { try? await center.add(request) }
    func removePending(_ ids: [String]) { center.removePendingNotificationRequests(withIdentifiers: ids) }
    func removeDelivered(_ ids: [String]) { center.removeDeliveredNotifications(withIdentifiers: ids) }
    func categories() async -> Set<UNNotificationCategory> { await center.notificationCategories() }
    func setCategories(_ categories: Set<UNNotificationCategory>) { center.setNotificationCategories(categories) }
}

@MainActor
final class GTGNotificationService {
    private let container: ModelContainer
    private let center: any GTGNotificationCenter
    /// Set while a guided mobility session plays (M7): GTG prompts pause like they do for a live workout.
    var guidedSessionStartedAt: Date?
    /// The last queued schedule change. Each change waits for the one before it, so a reschedule that started with
    /// an older program list can never add its requests after a newer one (or after sign-out) cleared them.
    private var tail: Task<Void, Never>?

    init(container: ModelContainer, center: any GTGNotificationCenter = SystemGTGNotificationCenter()) {
        self.container = container
        self.center = center
    }

    static func isGTG(_ identifier: String) -> Bool {
        identifier.hasPrefix(GTGNotificationContent.identifierPrefix)
            || identifier.hasPrefix(GTGNotificationContent.retryIdentifierPrefix)
            || identifier.hasPrefix(GTGNotificationContent.testIdentifierPrefix)
    }

    /// Adds the GTG category without dropping categories registered elsewhere.
    func registerCategory() async {
        var categories = await center.categories()
        categories = categories.filter { $0.identifier != GTGNotificationContent.categoryID }
        categories.insert(GTGNotificationContent.category())
        center.setCategories(categories)
    }

    /// Asked when the user saves a GTG program, never at launch.
    @discardableResult
    func requestAuthorization() async -> Bool {
        await center.requestAuthorization()
    }

    /// Replaces all pending GTG requests with the next 72h of prompts. Rest-timer and guided-player requests are
    /// counted first, so the total stays under iOS's 64 pending requests.
    /// `requestPermissionIfNeeded` is for foreground triggers only (app open): a program created by Claude over MCP
    /// arrives by sync without the editor ever asking for notification permission.
    func reschedule(now: Date = .now, requestPermissionIfNeeded: Bool = false) async {
        await serialized { await self.performReschedule(now: now, requestPermissionIfNeeded: requestPermissionIfNeeded) }
    }

    private func serialized(_ work: @escaping @MainActor () async -> Void) async {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        tail = task
        await task.value
    }

    private func performReschedule(now: Date, requestPermissionIfNeeded: Bool) async {
        guard let input = try? GTGScheduleInput.load(from: container.mainContext) else { return }
        var status = await center.authorizationStatus()
        if status == .notDetermined, requestPermissionIfNeeded, !input.programs.isEmpty {
            _ = await center.requestAuthorization()
            status = await center.authorizationStatus()
        }
        guard status == .authorized || status == .provisional else { return }

        let pending = await center.pendingRequests()
        let gtgIDs = pending.map(\.identifier).filter { $0.hasPrefix(GTGNotificationContent.identifierPrefix) }
        let limit = NotificationScheduler.budget(otherPending: pending.count - gtgIDs.count)
        let activeSince = [input.activeWorkoutStartedAt, guidedSessionStartedAt].compactMap { $0 }.max()
        let suppress = NotificationScheduler.suppressUntil(activeWorkoutStartedAt: activeSince,
                                                           now: now, timeZone: input.timeZone)
        let prompts = NotificationScheduler.prompts(for: input.programs, from: now, timeZone: input.timeZone,
                                                    limit: limit, suppressUntil: suppress)
        let byID = Dictionary(uniqueKeysWithValues: input.programs.map { ($0.id, $0) })

        center.removePending(gtgIDs)
        for prompt in prompts {
            if let request = GTGNotificationContent.request(for: prompt, programs: byID, timeZone: input.timeZone) {
                await center.add(request)
            }
        }
    }

    /// Sign-out: no GTG prompt (pending or still on the lock screen) may log for the next account.
    func removeAll() async {
        await serialized { await self.performRemoveAll() }
    }

    private func performRemoveAll() async {
        let pending = await center.pendingRequests().map(\.identifier).filter(Self.isGTG)
        center.removePending(pending)
        let delivered = await center.deliveredIdentifiers().filter(Self.isGTG)
        center.removeDelivered(delivered)
    }

    /// Debug helper for simulator verification: the same content, delivered in 5 s.
    func sendTestPrompt(for program: GTGProgramSnapshot) async {
        let item = GTGPromptProgram(programId: program.id, exerciseId: program.exerciseId,
                                    exerciseName: program.exerciseName, reps: program.repsPerSet)
        guard let content = GTGNotificationContent.content(for: [item]) else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        await center.add(UNNotificationRequest(identifier: GTGNotificationContent.testIdentifierPrefix + UUID().uuidString,
                                               content: content, trigger: trigger))
    }
}
