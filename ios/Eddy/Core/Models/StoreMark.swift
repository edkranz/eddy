import Foundation
import SwiftData

/// The store's own id, one local-only row written the first time the store is opened.
///
/// The sync cursor and the reference version live in UserDefaults but only hold for the store they were saved with.
/// UserDefaults keeps the id of that store too: when the two differ, the store was replaced (iOS offloaded the app on a
/// full iPhone, the store could not be opened, the app ran in memory for a launch), and both start over. Without this
/// the next sync asked only for newer rows and said "Synced" with no history, and exercises showed their ids.
@Model
final class StoreMark {
    var id: UUID

    init(id: UUID = UUID()) { self.id = id }

    /// The id of the store the cursor and the reference version in UserDefaults describe.
    nonisolated static let defaultsKey = "eddy.store.mark"

    /// Clears the cursor and the reference version unless they were saved with this store. A store from a build before
    /// the mark counts as another one: it downloads everything once more, which repairs one replaced back then.
    static func match(_ container: ModelContainer, defaults: UserDefaults) {
        let context = ModelContext(container)
        let mark = try? context.fetch(FetchDescriptor<StoreMark>()).first
        if let mark, defaults.string(forKey: defaultsKey) == mark.id.uuidString { return }
        defaults.removeObject(forKey: SyncEngine.cursorKey)
        defaults.removeObject(forKey: ReferenceLoader.versionKey)
        defaults.removeObject(forKey: defaultsKey)
        let current = mark ?? StoreMark()
        if mark == nil {
            context.insert(current)
            // Not written (disk full): the store stays unmarked, so the next launch starts over again.
            do { try context.save() } catch { return }
        }
        defaults.set(current.id.uuidString, forKey: defaultsKey)
    }
}
