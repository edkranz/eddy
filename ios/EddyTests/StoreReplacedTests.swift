import Foundation
import SwiftData
import Testing
@testable import Eddy

/// The sync cursor and the reference version live in UserDefaults but describe what the store holds. When the store is
/// replaced without them (iOS offloaded the app on a full iPhone, or the store could not be opened), the app said
/// "Synced" with no history, and showed exercise ids for names. `EddySchema.makeContainer` now notices.
@MainActor
struct StoreReplacedTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "store-\(UUID().uuidString)")
    var url: URL { directory.appending(path: "Eddy.store") }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A launch that synced and loaded the reference data.
    private func launchAndSync(_ defaults: UserDefaults) throws {
        _ = try EddySchema.makeContainer(url: url, defaults: defaults)
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)
    }

    private func expectStartsOver(_ defaults: UserDefaults, _ comment: Comment) {
        #expect(defaults.object(forKey: SyncEngine.cursorKey) == nil, comment)
        #expect(defaults.object(forKey: ReferenceLoader.versionKey) == nil, comment)
    }

    @Test func aMissingStoreStartsOver() throws {
        let defaults = makeDefaults()
        try launchAndSync(defaults)
        EddySchema.removeStoreFiles(at: url)

        _ = try EddySchema.makeContainer(url: url, defaults: defaults)

        expectStartsOver(defaults, "the store is new")
    }

    /// The store cannot be opened or replaced (disk full): the app runs in memory. What that launch synced is gone at
    /// the next one, which must download it again.
    @Test func whatALaunchInMemorySyncedIsDownloadedAgain() throws {
        let defaults = makeDefaults()
        try launchAndSync(defaults)
        EddySchema.removeStoreFiles(at: url)

        _ = try EddySchema.makeContainer(inMemory: true, defaults: defaults)
        expectStartsOver(defaults, "the store in memory is empty")
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)

        _ = try EddySchema.makeContainer(url: url, defaults: defaults)
        expectStartsOver(defaults, "the store on disk never got those rows")
    }

    /// A phone already in this state (a store with rows, written by a build that kept no mark in it) repairs itself on
    /// the first launch after the update, keeping its rows, and only once.
    @Test func aStoreFromAnOlderBuildStartsOverOnceAndKeepsItsRows() throws {
        try FileManager.default.copyItem(
            at: RepoFixtures.repoRoot.appending(path: "ios/EddyTests/Fixtures/legacy-schema-v1.store"), to: url)
        let defaults = makeDefaults()
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)

        let container = try EddySchema.makeContainer(url: url, defaults: defaults)
        expectStartsOver(defaults, "an unmarked store")
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSet>()) == 1)

        defaults.set(43, forKey: SyncEngine.cursorKey)
        defaults.set(8, forKey: ReferenceLoader.versionKey)
        _ = try EddySchema.makeContainer(url: url, defaults: defaults)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 43)
        #expect(defaults.integer(forKey: ReferenceLoader.versionKey) == 8)
    }

    /// The whole path: a replaced store gets the exercise names and the account's rows back without signing out.
    @Test func theNextLaunchLoadsTheNamesAndTheHistoryAgain() async throws {
        let defaults = makeDefaults()
        try launchAndSync(defaults)
        defaults.set(1_000_000, forKey: ReferenceLoader.versionKey)   // newer than the bundled file: "already loaded"
        EddySchema.removeStoreFiles(at: url)

        let container = try EddySchema.makeContainer(url: url, defaults: defaults)
        let context = container.mainContext
        try ReferenceLoader(context: context, api: nil, defaults: defaults).loadBundledIfNeeded()
        let api = FakeSyncAPI(responses: [SyncResponse(cursor: 42, hasMore: false, changes: [], rejected: [])])
        try await SyncEngine(context: context, api: api, defaults: defaults).sync()

        let pushdown = try #require(try Exercise.find(id: "triceps-pushdown-rope-attachment", in: context))
        #expect(pushdown.name != pushdown.id)
        #expect(try context.fetch(FetchDescriptor<Muscle>()).first { $0.id == "lower_back" }?.name == "Lower back")
        #expect(api.requests.map(\.cursor) == [0])
    }
}
