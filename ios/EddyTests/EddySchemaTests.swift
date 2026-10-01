import Foundation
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
}
