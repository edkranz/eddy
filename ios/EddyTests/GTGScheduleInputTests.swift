import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// A fake `NotificationCenterClient` (M8's name kept: every scheduler's tests use it).
@MainActor
final class FakeGTGCenter: NotificationCenterClient {
    var status: UNAuthorizationStatus = .authorized
    var lockScreen = true
    var timeSensitive = false
    var pending: [UNNotificationRequest] = []
    var delivered: [String] = []
    /// Delivered requests with content (`deliveredRequests`), for the stale-prompt cleanup (§9.8).
    var deliveredRequestList: [UNNotificationRequest] = []
    var categorySet: Set<UNNotificationCategory> = []
    /// Every `setCategories` call, in order.
    var categoryWrites: [Set<UNNotificationCategory>] = []
    /// The most requests pending at once.
    var maxPending = 0
    /// Suspends inside `add`, like the real center, so overlapping reschedules can interleave.
    var yieldOnAdd = false
    var authorizationRequests = 0

    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func settingsSnapshot() async -> NotificationSettingsSnapshot {
        NotificationSettingsSnapshot(status: status, alert: status == .authorized, sound: status == .authorized,
                                     lockScreen: lockScreen, timeSensitive: timeSensitive, timeSensitiveSupported: timeSensitive)
    }
    func requestAuthorization() async -> Bool { authorizationRequests += 1; status = .authorized; return true }
    func pendingRequests() async -> [UNNotificationRequest] { pending }
    func deliveredIdentifiers() async -> [String] { delivered }
    func deliveredRequests() async -> [UNNotificationRequest] { deliveredRequestList }
    func add(_ request: UNNotificationRequest) async {
        if yieldOnAdd { await Task.yield() }
        pending.removeAll { $0.identifier == request.identifier }
        pending.append(request)
        maxPending = max(maxPending, pending.count)
    }
    func removePending(_ ids: [String]) { pending.removeAll { ids.contains($0.identifier) } }
    func removeDelivered(_ ids: [String]) {
        delivered.removeAll { ids.contains($0) }
        deliveredRequestList.removeAll { ids.contains($0.identifier) }
    }
    func categories() async -> Set<UNNotificationCategory> { categorySet }
    func setCategories(_ categories: Set<UNNotificationCategory>) {
        categorySet = categories
        categoryWrites.append(categories)
    }

    var gtgIDs: [String] { pending.map(\.identifier).filter { $0.hasPrefix(GTGNotificationContent.identifierPrefix) } }
}

@MainActor
@Suite struct GTGScheduleInputTests {
    func request(_ id: String) -> UNNotificationRequest {
        UNNotificationRequest(identifier: id, content: UNMutableNotificationContent(),
                              trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false))
    }

    func sydneySettings(_ context: ModelContext) {
        let settings = UserSettings(id: UUID())
        settings.timezone = "Australia/Sydney"
        context.insert(settings)
    }

    @Test func loadsActiveProgramsWithNamesAndTheOpenAppWorkout() throws {
        let context = try GTGTestSupport.container().mainContext
        let active = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        let paused = GTGProgram(exerciseId: "pushups", repsPerSet: 8, active: false)
        let deleted = GTGProgram(exerciseId: "pullups", repsPerSet: 3)
        deleted.deletedAt = .now
        [active, paused, deleted].forEach(context.insert)
        let started = GTGTestSupport.utc("2026-10-02T00:00:00Z")
        context.insert(Workout(name: "Push", startedAt: started))
        let imported = Workout(name: "Hevy", startedAt: started.addingTimeInterval(60))
        imported.source = "hevy_import"
        context.insert(imported)
        sydneySettings(context)
        try context.save()

        let input = try GTGScheduleInput.load(from: context)
        #expect(input.programs.map(\.id) == [active.id])
        #expect(input.programs.first?.exerciseName == "pullups") // no Exercise row → falls back to the id
        #expect(input.activeWorkoutStartedAt == started)
        #expect(input.timeZone.identifier == "Australia/Sydney")
    }

    @Test func rescheduleStaysUnder64WithOtherPendingAndKeepsThemIntact() async throws {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "06:00", windowEnd: "22:00",
                                  intervalMin: 15, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        sydneySettings(context)
        try context.save()
        let center = FakeGTGCenter()
        center.pending = [request("eddy.rest-timer")] + (0..<9).map { request("eddy.guided.\($0)") } + [request("gtg.1")]
        let service = GTGNotificationService(container: context.container, center: center)

        await service.reschedule(now: GTGTestSupport.utc("2026-10-01T19:00:00Z"))

        #expect(center.gtgIDs.count == NotificationScheduler.budget(otherPending: 10)) // 50
        #expect(!center.gtgIDs.contains("gtg.1"))
        #expect(center.pending.count <= NotificationScheduler.maxPendingTotal)
        #expect(center.pending.contains { $0.identifier == "eddy.rest-timer" })
        #expect(center.pending.filter { $0.identifier.hasPrefix("eddy.guided.") }.count == 9)
    }

    @Test func nothingIsScheduledWithoutPermission() async throws {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        try context.save()
        let center = FakeGTGCenter()
        center.status = .denied
        await GTGNotificationService(container: context.container, center: center).reschedule(now: .now)
        #expect(center.gtgIDs.isEmpty)
    }

    @Test func aGuidedSessionSuppressesTheRestOfTheDayLikeAWorkout() async throws {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                  weekdays: [1, 2, 3, 4, 5, 6, 7]))
        sydneySettings(context)
        try context.save()
        let center = FakeGTGCenter()
        let service = GTGNotificationService(container: context.container, center: center)
        let now = GTGTestSupport.utc("2026-10-02T00:30:00Z") // Fri 10:30 local
        service.guidedSessionStartedAt = now
        await service.reschedule(now: now)
        let fireDates = center.pending.map(\.identifier).filter { $0.hasPrefix("gtg.") }
            .compactMap { Double($0.dropFirst(4)) }.map { Date(timeIntervalSince1970: $0) }
        // Fri 11:00–17:00 are gone; the next prompt is Sat 09:00 AEST. Sat 9 + Sun 9 + Mon 09–11 AEDT 3.
        #expect(fireDates.min() == GTGTestSupport.utc("2026-10-02T23:00:00Z"))
        #expect(center.gtgIDs.count == 21)
        service.guidedSessionStartedAt = nil
        await service.reschedule(now: now)
        #expect(center.gtgIDs.contains(GTGNotificationContent.identifier(for: GTGTestSupport.utc("2026-10-02T01:00:00Z"))))
    }

    /// Finding: the countdowns (Today card, GTG screens, Live Activity) ignored a guided session that had logged
    /// nothing yet (its workout row starts with the first hold), so they showed a prompt that would not fire.
    @Test func theNextPromptFollowsAGuidedSessionToo() throws {
        let context = try GTGTestSupport.container().mainContext
        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "09:00", windowEnd: "17:00",
                                  weekdays: [1, 2, 3, 4, 5, 6, 7]))
        sydneySettings(context)
        try context.save()
        let now = GTGTestSupport.utc("2026-10-02T00:30:00Z") // Fri 10:30 local
        #expect(try GTGScheduleInput.load(from: context, now: now).nextPrompt(now: now) == GTGTestSupport.utc("2026-10-02T01:00:00Z"))
        let guided = try GTGScheduleInput.load(from: context, now: now, guidedSessionStartedAt: now)
        #expect(guided.nextPrompt(now: now) == GTGTestSupport.utc("2026-10-02T23:00:00Z"))   // Sat 09:00, as scheduled
    }

    @Test func removeAllClearsPendingAndDeliveredGTGOnly() async throws {
        let context = try GTGTestSupport.container().mainContext
        let center = FakeGTGCenter()
        center.pending = [request("gtg.1"), request("gtgretry.x"), request("eddy.rest-timer")]
        center.delivered = ["gtg.0", "gtgretry.y", "eddy.guided.0"]
        await GTGNotificationService(container: context.container, center: center).removeAll()
        #expect(center.pending.map(\.identifier) == ["eddy.rest-timer"])
        #expect(center.delivered == ["eddy.guided.0"])
    }

    @Test func registerCategoryKeepsOtherCategories() async throws {
        let context = try GTGTestSupport.container().mainContext
        let center = FakeGTGCenter()
        center.categorySet = [UNNotificationCategory(identifier: "OTHER", actions: [], intentIdentifiers: [])]
        await GTGNotificationService(container: context.container, center: center).registerCategory()
        #expect(Set(center.categorySet.map(\.identifier))
                == ["OTHER", GTGNotificationContent.categoryID, GTGNotificationContent.multiCategoryID])
    }

    @Test func aLoggedSetIsVisibleToTheSyncOutboxOnTheMainContext() async throws {
        let container = try GTGTestSupport.container()
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5)
        container.mainContext.insert(program)
        program.needsSync = false
        try container.mainContext.save()
        try await GTGLogStore(modelContainer: container).log(
            [GTGLogEntry(programId: program.id, exerciseId: "pullups", reps: 5, status: .done)], at: .now)
        let dirty = try GTGSet.fetchDirty(in: container.mainContext)
        #expect(dirty.count == 1)
    }

    /// A program deleted while an earlier reschedule is still adding requests must not keep stale prompts.
    @Test func overlappingReschedulesRunInOrder() async throws {
        let context = try GTGTestSupport.container().mainContext
        let program = GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "06:00", windowEnd: "22:00",
                                 intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7])
        context.insert(program)
        sydneySettings(context)
        try context.save()
        let center = FakeGTGCenter()
        center.yieldOnAdd = true
        let service = GTGNotificationService(container: context.container, center: center)
        let now = GTGTestSupport.utc("2026-10-01T19:00:00Z")

        let first = Task { await service.reschedule(now: now) }
        while center.pending.isEmpty { await Task.yield() }
        program.markDeleted()
        try context.save()
        await service.reschedule(now: now)
        await first.value

        #expect(center.gtgIDs.isEmpty)
    }

    /// A program Claude created over MCP reaches the app by sync; the user never opened the editor, so opening the
    /// app must offer notification permission (the explanation screen first) instead of silently scheduling nothing.
    @Test func foregroundRescheduleAsksForPermissionWhenAProgramExists() async throws {
        let context = try GTGTestSupport.container().mainContext
        let center = FakeGTGCenter()
        center.status = .notDetermined
        let permissions = NotificationPermissionService(center: center, defaults: makeDefaults(), readsActivities: false)
        let service = GTGNotificationService(container: context.container, center: center, defaults: makeDefaults())
        service.permissions = permissions
        await service.reschedule(now: .now, requestPermissionIfNeeded: true)
        #expect(permissions.pendingExplanation == nil) // no program yet: never ask at launch

        context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        try context.save()
        await service.reschedule(now: .now)
        #expect(permissions.pendingExplanation == nil) // background paths never prompt
        await service.reschedule(now: .now, requestPermissionIfNeeded: true)
        #expect(permissions.pendingExplanation == .gtgProgram)
        #expect(center.authorizationRequests == 0)      // iOS is only asked after "Turn on"
        await permissions.request()
        #expect(center.authorizationRequests == 1)
        await service.reschedule(now: .now)
        #expect(!center.gtgIDs.isEmpty)
    }
}
