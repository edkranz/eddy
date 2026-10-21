import Foundation
import SQLite3
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct EddySchemaTests {
    @Test func unreadableStoreIsReplacedInsteadOfCrashing() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        try Data("not a sqlite database".utf8).write(to: url)
        let container = try EddySchema.makeContainer(url: url)
        let context = ModelContext(container)
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        try context.save()
        #expect(try context.fetch(FetchDescriptor<Muscle>()).count == 1)
    }

    /// A replaced store is empty, so the sync cursor and reference version that described the old
    /// store must go too; otherwise the next sync pulls only newer rows and the bundled exercise
    /// library is skipped as "already loaded".
    @Test func replacingUnreadableStoreResetsSyncCursorAndReferenceVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        try Data("not a sqlite database".utf8).write(to: url)
        let defaults = makeDefaults()
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)

        _ = try EddySchema.makeContainer(url: url, defaults: defaults)

        #expect(defaults.object(forKey: SyncEngine.cursorKey) == nil)
        #expect(defaults.object(forKey: ReferenceLoader.versionKey) == nil)
    }

    /// An unopenable store is moved aside, never deleted: rows not yet synced stay recoverable. Only the newest
    /// recoveries are kept.
    @Test func anUnreadableStoreIsMovedAsideNotDeleted() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        let original = Data("not a sqlite database".utf8)
        try original.write(to: url)

        _ = try EddySchema.makeContainer(url: url, defaults: makeDefaults())

        let root = EddySchema.recoveredStoresDirectory(for: url)
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        #expect(folders.count == 1)
        let kept = try Data(contentsOf: try #require(folders.first).appending(path: "Eddy.store"))
        #expect(kept == original)

        for day in 1...3 {
            try original.write(to: url)
            EddySchema.moveStoreFilesAside(at: url, now: Date(timeIntervalSince1970: Double(day) * 86_400))
        }
        let after = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        #expect(after.count == EddySchema.keepRecovered)
    }

    @Test func openingHealthyStoreKeepsSyncCursor() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        let defaults = makeDefaults()
        _ = try EddySchema.makeContainer(url: url, defaults: defaults)
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)

        _ = try EddySchema.makeContainer(url: url, defaults: defaults)

        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 42)
        #expect(defaults.integer(forKey: ReferenceLoader.versionKey) == 7)
    }

    /// Reconciliation R7: GTG notification actions (M8) write while the phone is locked, so the
    /// store must be readable after first unlock, never `complete`.
    @Test func storeUsesCompleteUntilFirstUserAuthentication() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        let container = try EddySchema.makeContainer(url: url)
        let context = ModelContext(container)
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        try context.save()
        #expect(EddySchema.storeFileProtection == .completeUntilFirstUserAuthentication)

        var applied: [String: FileProtectionType] = [:]
        EddySchema.applyFileProtection(at: url) { attrs, path in
            applied[path] = attrs[.protectionKey] as? FileProtectionType
        }
        #expect(applied[dir.path] == .completeUntilFirstUserAuthentication)
        #expect(applied[url.path] == .completeUntilFirstUserAuthentication)
        #expect(!applied.values.contains(.complete))

        // The simulator has no data protection and reports nil; a device reports the class.
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        if let actual = attrs[.protectionKey] as? FileProtectionType {
            #expect(actual == .completeUntilFirstUserAuthentication)
        }
    }

    // MARK: Indexes (perf H5)

    /// The columns each table must have an index on: the foreign keys the app fetches by, and `needsSync`, which
    /// every sync run's outbox filters every synced table on.
    static let indexedColumns: [String: [String]] = [
        "ZWORKOUTSET": ["ZWORKOUTEXERCISEID", "ZNEEDSSYNC"],
        "ZWORKOUTEXERCISE": ["ZWORKOUTID", "ZEXERCISEID", "ZNEEDSSYNC"],
        "ZGTGSET": ["ZAT", "ZPROGRAMID", "ZNEEDSSYNC"],
        "ZPLANNEDWORKOUT": ["ZDATE", "ZSTATUS", "ZNEEDSSYNC"],
        "ZIMPORTEDACTIVITY": ["ZHKUUID", "ZNEEDSSYNC"],
        "ZWORKOUT": ["ZNEEDSSYNC"],
        "ZUSERSETTINGS": ["ZNEEDSSYNC"],
        "ZFOODLOG": ["ZNEEDSSYNC"],
    ]

    /// Each table's indexed columns (single-column indexes), read from the SQLite file.
    static func indexedColumns(at url: URL) throws -> [String: Set<String>] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        let sql = "SELECT m.tbl_name, i.name FROM sqlite_master m, pragma_index_info(m.name) i WHERE m.type = 'index'"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        defer { sqlite3_finalize(statement) }
        var result: [String: Set<String>] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let table = sqlite3_column_text(statement, 0), let column = sqlite3_column_text(statement, 1) else { continue }
            result[String(cString: table), default: []].insert(String(cString: column))
        }
        return result
    }

    @Test func aNewStoreHasTheForeignKeyAndOutboxIndexes() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        let container = try EddySchema.makeContainer(url: url, defaults: makeDefaults())
        let context = ModelContext(container)
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        try context.save()

        let indexed = try Self.indexedColumns(at: url)
        for (table, columns) in Self.indexedColumns {
            for column in columns {
                #expect(indexed[table]?.contains(column) == true, "\(table).\(column) has no index")
            }
        }
    }

    /// A store written by a build without the indexes (`Fixtures/legacy-schema-v1.store`, every synced table with a
    /// row) opens in place by lightweight migration: no rows lost, the sync cursor kept (a replaced store would reset
    /// it), and the indexes created.
    @Test func aStoreFromBeforeTheIndexesMigratesInPlace() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        try FileManager.default.copyItem(at: RepoFixtures.repoRoot.appending(path: "ios/EddyTests/Fixtures/legacy-schema-v1.store"),
                                         to: url)
        let defaults = makeDefaults()
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set(7, forKey: ReferenceLoader.versionKey)

        let container = try EddySchema.makeContainer(url: url, defaults: defaults)

        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 42)
        #expect(defaults.integer(forKey: ReferenceLoader.versionKey) == 7)
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<Muscle>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutSet>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<WorkoutExercise>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<GTGSet>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<PlannedWorkout>()) == 1)
        // Rest-and-run spec §3.1: a plan stored before `kind` existed migrates as a strength plan, unmatched.
        let plan = try #require(try context.fetch(FetchDescriptor<PlannedWorkout>()).first)
        #expect(plan.kindValue == .strength)
        #expect(plan.activityId == nil)
        #expect(plan.matchLocked == false)
        #expect(try context.fetchCount(FetchDescriptor<ImportedActivity>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<UserSettings>()) == 1)
        let wexId = try #require(try context.fetch(FetchDescriptor<WorkoutExercise>()).first?.id)
        #expect(try WorkoutSet.forExercise(wexId, in: context).count == 1)
        // The backlog batch's new fields take their defaults on old rows (sync contract 6).
        #expect(plan.docRev == 0)
        let wex = try #require(try context.fetch(FetchDescriptor<WorkoutExercise>()).first)
        #expect(wex.excludeFromTrends == false)
        #expect(wex.fromPlan == false)
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        #expect(!exercises.isEmpty)
        #expect(exercises.allSatisfy { $0.equipmentAlternatives.isEmpty })
        #expect(try context.fetchCount(FetchDescriptor<ExerciseSettings>()) == 0)

        let indexed = try Self.indexedColumns(at: url)
        for (table, columns) in Self.indexedColumns {
            for column in columns {
                #expect(indexed[table]?.contains(column) == true, "\(table).\(column) has no index after migration")
            }
        }
    }
}
