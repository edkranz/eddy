import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// Sign-out and account switch must leave nothing of the previous account behind, across every milestone's models.
@MainActor
struct AccountResetTests {
    private func count<T: SyncRecord>(_ type: T.Type, in context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<T>())
    }

    @Test func wipeRemovesEverySyncedModel() throws {
        let context = try makeContext()
        context.insert(Exercise(id: "pushups", name: "Pushups"))          // reference row: kept
        for record in SyncFixtures.oneOfEach() { context.insert(record) }
        let cached = Food(dto: FoodDTO(id: "off-123", source: "off", name: "Bar", brand: nil, barcode: "123",
                                       proteinPer100g: 20, kcalPer100g: nil, servings: []))
        cached.lastUsedAt = t0
        context.insert(cached)
        try context.save()

        try LocalStore.wipeUserData(context)

        for type in SyncRegistry.types where type != Exercise.self {
            #expect(try count(type, in: context) == 0, "\(type.tableName) survived the wipe")
        }
        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.id) == ["pushups"])
        #expect(try context.fetch(FetchDescriptor<Food>()).first?.lastUsedAt == nil)
    }

    private func gtgRequest(_ id: String) -> UNNotificationRequest {
        UNNotificationRequest(identifier: id, content: UNMutableNotificationContent(),
                              trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))
    }

    /// A forced sign-out keeps the data; when another account then signs in, the claim wipes the store and must also
    /// drop the previous account's GTG prompts (pending and on the lock screen), live workout and cached state.
    @Test func claimingForAnotherAccountClearsStateOutsideTheStore() async throws {
        let center = FakeGTGCenter()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        let previous = UUIDv7.make(), next = UUIDv7.make()
        #expect(await app.claimStore(for: previous) == false)            // first owner: nothing to wipe

        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        #expect(app.activeSession != nil)
        await app.trainingState.refresh()
        #expect(app.trainingState.state != nil)
        center.pending = [gtgRequest(GTGNotificationContent.identifierPrefix + "a"),
                          gtgRequest(GTGNotificationContent.retryIdentifierPrefix + "b"),
                          gtgRequest("rest-timer")]
        center.delivered = [GTGNotificationContent.identifierPrefix + "c"]

        #expect(await app.claimStore(for: previous) == false)            // same account: keep everything
        #expect(app.activeSession != nil)
        #expect(center.pending.count == 3)

        #expect(await app.claimStore(for: next) == true)
        #expect(app.activeSession == nil)
        #expect(app.trainingState.state == nil)
        #expect(center.pending.map(\.identifier) == ["rest-timer"])
        #expect(center.delivered.isEmpty)
        #expect(try app.context.fetchCount(FetchDescriptor<Workout>()) == 0)
    }

    /// A reschedule queued while sign-out removes the notifications (a GTG log, a sync) must not add the old
    /// account's prompts back before its data is wiped.
    @Test func aRescheduleDuringSignOutAddsNothingBack() async throws {
        let center = FakeGTGCenter()
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        app.context.insert(GTGProgram(exerciseId: "pullups", repsPerSet: 5, windowStart: "00:00", windowEnd: "23:59",
                                      intervalMin: 30, weekdays: [1, 2, 3, 4, 5, 6, 7]))
        try app.context.save()
        await app.notifications.rescheduleAll()
        #expect(!center.gtgIDs.isEmpty)
        center.yieldOnAdd = true

        let signOut = Task { await app.signOut() }
        let reschedule = Task { await app.notifications.rescheduleAll(reason: "gtg log") }
        await signOut.value
        await reschedule.value

        #expect(center.gtgIDs.isEmpty)
    }
}

@MainActor
struct ReferenceImportPerformanceTests {
    /// First launch imports the bundled reference.json (1040 exercises, 1588 AFCD foods, skills) into an on-disk store.
    /// It runs on the main actor during launch, so it must stay well under a few seconds even in a Debug build.
    @Test func firstLaunchImportOfTheBundledReferenceIsFast() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "eddy-ref-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = makeDefaults()
        let container = try EddySchema.makeContainer(url: dir.appending(path: "Eddy.store"), defaults: defaults)
        let context = container.mainContext
        let loader = ReferenceLoader(context: context, api: nil, defaults: defaults)

        let clock = ContinuousClock()
        var imported = false
        let first = try clock.measure { imported = try loader.loadBundledIfNeeded() }
        #expect(imported)
        #expect(try context.fetchCount(FetchDescriptor<Exercise>()) >= 1000)
        #expect(try context.fetchCount(FetchDescriptor<Food>()) >= 1500)
        #expect(try context.fetchCount(FetchDescriptor<SkillStep>()) > 100)
        #expect(first < .seconds(3), "first-launch reference import took \(first)")

        // Every later launch only checks the version.
        let later = try clock.measure { imported = try loader.loadBundledIfNeeded() }
        #expect(!imported)
        #expect(later < .milliseconds(100), "version check took \(later)")
        print("reference import: first launch \(first), later launches \(later)")
    }
}
