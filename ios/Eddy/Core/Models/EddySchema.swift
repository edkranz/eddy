import Foundation
import SwiftData

/// All SwiftData model types and the container factory.
enum EddySchema {
    static let models: [any PersistentModel.Type] = [
        Muscle.self, Exercise.self, UserSettings.self, EquipmentProfile.self,
        RoutineFolder.self, Routine.self, Workout.self, WorkoutExercise.self, WorkoutSet.self,
        RejectedChange.self,
        BodyMeasurement.self, ProgressPhoto.self,
        MuscleOverride.self, ExerciseSettings.self,
        PlannedWorkout.self,
        Skill.self, SkillStep.self, SkillGoal.self, SkillMeasurement.self,
        ImportedActivity.self,
        GTGProgram.self, GTGSet.self,
        Food.self, CustomFood.self, FoodLog.self, SavedMeal.self,
    ]

    /// Every indexed model's `needsSync` carries this hash modifier (perf H5). SwiftData leaves `#Index` out of an
    /// entity's version hash, so adding indexes alone would open an existing store as it is, without them; the changed
    /// hash makes SwiftData run a lightweight migration, which builds the new indexes and keeps every row
    /// (`EddySchemaTests.aStoreFromBeforeTheIndexesMigratesInPlace`). Change it whenever indexes are added again.
    static let indexHashModifier = "indexes-1"

    /// Opens the store. If an on-disk store cannot be opened (a migration SwiftData can't perform, for example), its
    /// files are moved aside to `Application Support/Recovered stores/<date>/` — never deleted: rows not yet synced (a
    /// workout in progress, offline GTG sets) stay recoverable — and a fresh store is created. The sync cursor and
    /// reference version in `defaults` describe the old store, so they are cleared too: the next launch reloads the
    /// bundled reference data and the next sync re-downloads everything the server has.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil,
                              defaults: UserDefaults = .standard) throws -> ModelContainer {
        let schema = Schema(models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("Eddy", schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration("Eddy", schema: schema, url: url)
        } else {
            config = ModelConfiguration("Eddy", schema: schema)
        }
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: [config])
        } catch where !inMemory {
            moveStoreFilesAside(at: config.url)
            container = try ModelContainer(for: schema, configurations: [config])
            defaults.removeObject(forKey: SyncEngine.cursorKey)
            defaults.removeObject(forKey: ReferenceLoader.versionKey)
        }
        if !inMemory { applyFileProtection(at: config.url) }
        return container
    }

    /// Reconciliation R7: readable after first unlock so GTG notification actions (M8) can write
    /// while the phone is locked. Never `.complete`.
    static let storeFileProtection: FileProtectionType = .completeUntilFirstUserAuthentication

    /// Pins the protection class on the store directory (new files inherit it) and on the
    /// store files, so an app-wide default-data-protection entitlement cannot tighten it.
    /// `setAttributes` is injectable because the simulator has no data protection and neither
    /// stores nor reports the class; tests record the calls instead.
    static func applyFileProtection(
        at url: URL,
        setAttributes: ([FileAttributeKey: Any], String) throws -> Void = {
            try FileManager.default.setAttributes($0, ofItemAtPath: $1)
        }
    ) {
        let fm = FileManager.default
        let attributes: [FileAttributeKey: Any] = [.protectionKey: storeFileProtection]
        try? setAttributes(attributes, url.deletingLastPathComponent().path)
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: url.path + suffix) {
            try? setAttributes(attributes, url.path + suffix)
        }
    }

    /// Where an unopenable store's files go, one dated folder per recovery; only the newest `keepRecovered` are kept.
    static func recoveredStoresDirectory(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("Recovered stores", isDirectory: true)
    }
    static let keepRecovered = 2

    static func moveStoreFilesAside(at url: URL, now: Date = .now) {
        let fm = FileManager.default
        let root = recoveredStoresDirectory(for: url)
        let folder = root.appendingPathComponent(ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-"),
                                                 isDirectory: true)
        // Nowhere to keep them: leave them. Opening fails again and the app runs on a store in memory (AppModel).
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: url.path + suffix) {
            let source = URL(fileURLWithPath: url.path + suffix)
            let target = folder.appendingPathComponent(source.lastPathComponent)
            try? fm.moveItem(at: source, to: target)
        }
        let kept = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in kept.dropFirst(keepRecovered) { try? fm.removeItem(at: old) }
    }

    static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}
