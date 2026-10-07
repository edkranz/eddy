import Foundation
import SwiftData

/// Loads reference data (muscles, exercises): the bundled reference.json on first launch
/// (so the library works offline), then deltas from GET /v1/reference?since=<version>.
@MainActor
final class ReferenceLoader {
    nonisolated static let versionKey = "eddy.reference.version"

    private let context: ModelContext
    private let api: (any ReferenceAPI)?
    private let defaults: UserDefaults
    private let bundled: () throws -> Data
    private let bundledVersion: () -> Int?

    init(context: ModelContext, api: (any ReferenceAPI)?, defaults: UserDefaults = .standard,
         bundled: @escaping () throws -> Data = ReferenceLoader.bundledReferenceData,
         bundledVersion: @escaping () -> Int? = ReferenceLoader.bundledReferenceVersion) {
        self.context = context
        self.api = api
        self.defaults = defaults
        self.bundled = bundled
        self.bundledVersion = bundledVersion
    }

    /// The reference version currently loaded, or nil if nothing has been loaded yet.
    var version: Int? {
        get { defaults.object(forKey: Self.versionKey) as? Int }
        set { defaults.set(newValue, forKey: Self.versionKey) }
    }

    /// Imports the bundled file if it is newer than what is loaded. Returns true if it imported.
    @discardableResult
    func loadBundledIfNeeded() throws -> Bool {
        // Every launch runs this on the main actor: the version sidecar answers without reading the 2 MB file.
        if let version, let shipped = bundledVersion(), version >= shipped { return false }
        let data = try bundled()
        // Every launch runs this on the main actor: compare the version before decoding ~2 MB of rows.
        if let version, version >= (try JSONDecoder().decode(VersionProbe.self, from: data)).version { return false }
        try apply(try JSONDecoder().decode(ReferencePayload.self, from: data))
        return true
    }

    private struct VersionProbe: Decodable, Sendable { let version: Int }

    /// Fetches and applies the server delta. Returns the new version.
    @discardableResult
    func refresh() async throws -> Int {
        guard let api else { return version ?? 0 }
        let payload = try await api.reference(since: version ?? 0)
        if payload.version > (version ?? 0) || payload.muscles != nil || payload.exercises != nil || payload.skills != nil
            || payload.foods != nil {
            try apply(payload)
        }
        return version ?? 0
    }

    private func apply(_ payload: ReferencePayload) throws {
        if let muscles = payload.muscles { try Muscle.upsert(rows: muscles, in: context) }
        if let exercises = payload.exercises { try Exercise.upsertReference(rows: exercises, in: context) }
        try ReferenceSkills.apply(payload.skillPayload, in: context)
        try FoodReferenceImporter.upsert(payload.foods ?? [], in: context)
        try context.save()
        version = max(version ?? 0, payload.version)
    }

    /// `version.json` beside reference.json (the data build writes both); nil when missing or unreadable.
    nonisolated static func bundledReferenceVersion() -> Int? {
        guard let url = Bundle.main.url(forResource: "version", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode(VersionProbe.self, from: data))?.version
    }

    nonisolated static func bundledReferenceData() throws -> Data {
        guard let url = Bundle.main.url(forResource: "reference", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }
}
