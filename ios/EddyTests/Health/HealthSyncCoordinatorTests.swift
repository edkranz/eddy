import Foundation
import Observation
import SwiftData
import Testing
@testable import Eddy

@MainActor
final class SyncLog {
    /// How many workout queries had run each time sync was called.
    var workoutQueriesAtSync: [Int] = []
}

final class ObservationFlag: @unchecked Sendable {
    private(set) var fired = false
    func fire() { fired = true }
}

@MainActor
@Suite struct HealthSyncCoordinatorTests {
    let container: ModelContainer
    let defaults = HealthTestSupport.defaults()
    let fake = FakeHealthService()
    init() throws { container = try HealthTestSupport.container() }

    func make(_ log: SyncLog) -> HealthSyncCoordinator {
        let fake = self.fake
        let context = container.mainContext
        return HealthSyncCoordinator(
            service: fake, context: context, defaults: defaults,
            syncNow: { log.workoutQueriesAtSync.append(fake.workoutAnchorsSeen.count) },
            exporter: WorkoutHealthExporter(service: fake, context: context, defaults: defaults, candidates: { [] })
        )
    }

    @Test func doesNothingBeforeAuthorization() async {
        let log = SyncLog()
        await make(log).importAndSync()
        #expect(fake.workoutAnchorsSeen.isEmpty)
        #expect(log.workoutQueriesAtSync.isEmpty)
    }

    @Test func authorizationPullsFirstThenImportsAndPushes() async throws {
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        let log = SyncLog()
        let coordinator = make(log)
        await coordinator.requestAuthorization()

        #expect(fake.authorizationRequests == 1)
        #expect(coordinator.hasRequestedAuthorization)
        #expect(defaults.object(forKey: HealthDefaults.exportSince) != nil)
        #expect(fake.observing)
        #expect(log.workoutQueriesAtSync == [0, 1])
        #expect(try container.mainContext.fetch(FetchDescriptor<ImportedActivity>()).count == 1)
        #expect(coordinator.lastImportAt != nil)
        #expect(coordinator.lastError == nil)
    }

    /// The connect button shows a spinner while the permission sheet is up, not the plain "Connect" prompt.
    @Test func isAuthorizingWhileThePermissionSheetIsUp() async {
        let coordinator = make(SyncLog())
        var duringSheet: Bool?
        fake.onRequestAuthorization = { duringSheet = coordinator.isAuthorizing }
        #expect(coordinator.isAuthorizing == false)
        await coordinator.requestAuthorization()
        #expect(duringSheet == true)
        #expect(coordinator.isAuthorizing == false)
    }

    /// Settings flips to the connected state as soon as the sheet closes; the import runs after that.
    @Test func connectedStateIsObservableBeforeTheImportFinishes() async {
        var connectedAtFirstSync: Bool?
        var authorizingAtFirstSync: Bool?
        var coordinator: HealthSyncCoordinator!
        let context = container.mainContext
        coordinator = HealthSyncCoordinator(
            service: fake, context: context, defaults: defaults,
            syncNow: {
                if connectedAtFirstSync == nil {
                    connectedAtFirstSync = coordinator.hasRequestedAuthorization
                    authorizingAtFirstSync = coordinator.isAuthorizing
                }
            },
            exporter: WorkoutHealthExporter(service: fake, context: context, defaults: defaults, candidates: { [] })
        )
        let changed = ObservationFlag()
        withObservationTracking { _ = coordinator.hasRequestedAuthorization } onChange: { changed.fire() }
        await coordinator.requestAuthorization()
        #expect(changed.fired)
        #expect(connectedAtFirstSync == true)
        #expect(authorizingAtFirstSync == false)
    }

    @Test func failedAuthorizationStopsAuthorizing() async {
        fake.isAvailable = false
        let coordinator = make(SyncLog())
        await coordinator.requestAuthorization()
        #expect(coordinator.isAuthorizing == false)
        #expect(coordinator.hasRequestedAuthorization == false)
    }

    @Test func importWithExistingCursorSyncsOnceAfterImport() async {
        defaults.set(true, forKey: HealthDefaults.requested)
        defaults.set(42, forKey: HealthDefaults.syncCursor)
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        let log = SyncLog()
        await make(log).importAndSync()
        #expect(log.workoutQueriesAtSync == [1])
    }

    /// perf M3: an import that found nothing new pushes nothing (it ran a full sync on every activation).
    @Test func anImportWithNothingNewDoesNotSync() async {
        defaults.set(true, forKey: HealthDefaults.requested)
        defaults.set(42, forKey: HealthDefaults.syncCursor)
        let log = SyncLog()
        await make(log).importAndSync()
        #expect(log.workoutQueriesAtSync.isEmpty)
        #expect(fake.workoutAnchorsSeen.count == 1)     // the import itself still ran
    }

    @Test func reauthorizingKeepsTheOriginalExportSince() async {
        defaults.set(1_000.0, forKey: HealthDefaults.exportSince)
        await make(SyncLog()).requestAuthorization()
        #expect(defaults.double(forKey: HealthDefaults.exportSince) == 1_000)
    }

    @Test func reportsUnavailableHealth() async {
        fake.isAvailable = false
        let coordinator = make(SyncLog())
        await coordinator.requestAuthorization()
        #expect(coordinator.lastError == "Apple Health isn't available on this device.")
        #expect(fake.authorizationRequests == 0)
    }

    @Test func finishingAWorkoutExportsIt() async throws {
        defaults.set(true, forKey: HealthDefaults.requested)
        defaults.set(Date.now.addingTimeInterval(-3_600).timeIntervalSince1970, forKey: HealthDefaults.exportSince)
        let id = UUIDv7.make()
        let fake = self.fake
        let coordinator = HealthSyncCoordinator(
            service: fake, context: container.mainContext, defaults: defaults, syncNow: {},
            exporter: WorkoutHealthExporter(service: fake, context: container.mainContext, defaults: defaults, candidates: {
                [WorkoutExportCandidate(id: id, source: "app", startedAt: .now.addingTimeInterval(-600), endedAt: .now,
                                        deleted: false, workingSetCategories: ["strength"])]
            })
        )
        await coordinator.workoutFinished()
        #expect(fake.saved.map(\.eddyWorkoutId) == [id])
    }

    @Test func anotherAccountForgetsTheHealthAnchors() throws {
        defaults.set(Data([1]), forKey: HealthDefaults.workoutAnchor)
        defaults.set(Data([2]), forKey: HealthDefaults.bodyMassAnchor)
        defaults.set(1.0, forKey: HealthDefaults.lastImportAt)
        defaults.set(true, forKey: HealthDefaults.requested)
        let context = container.mainContext
        #expect(try LocalStore.claim(for: "user-a", defaults: defaults, context) == false)
        #expect(defaults.data(forKey: HealthDefaults.workoutAnchor) == Data([1]))
        #expect(try LocalStore.claim(for: "user-b", defaults: defaults, context))
        #expect(defaults.data(forKey: HealthDefaults.workoutAnchor) == nil)
        #expect(defaults.data(forKey: HealthDefaults.bodyMassAnchor) == nil)
        #expect(defaults.object(forKey: HealthDefaults.lastImportAt) == nil)
        // Permission is per device, not per account.
        #expect(defaults.bool(forKey: HealthDefaults.requested))
    }

    @Test func uiTestingUsesAnUnavailableHealthService() {
        #expect(DisabledHealthService().isAvailable == false)
    }
}
