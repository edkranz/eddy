import Foundation
import SwiftData

struct HealthImportSummary: Equatable, Sendable {
    var activitiesAdded = 0
    var activitiesUpdated = 0
    var activitiesDeleted = 0
    var weightsAdded = 0
    var settingsChanged = false
}

/// Copies Apple Health data into SwiftData rows marked `needsSync`. Anchors make every run incremental.
@MainActor
final class HealthImporter {
    private let service: any HealthService
    private let context: ModelContext
    private let defaults: UserDefaults

    init(service: any HealthService, context: ModelContext, defaults: UserDefaults) {
        self.service = service
        self.context = context
        self.defaults = defaults
    }

    func run() async throws -> HealthImportSummary {
        var summary = HealthImportSummary()
        let workouts = try await importWorkouts()
        summary.activitiesAdded = workouts.added
        summary.activitiesUpdated = workouts.updated
        summary.activitiesDeleted = workouts.deleted
        summary.weightsAdded = try await importBodyMass()
        summary.settingsChanged = try await importProfile()
        defaults.set(Date.now.timeIntervalSince1970, forKey: HealthDefaults.lastImportAt)
        return summary
    }

    /// Fetches made to look up the local rows of a batch (tests check one per batch, not one per workout).
    private(set) var activityFetches = 0
    static let lookupChunk = 500

    func importWorkouts() async throws -> (added: Int, updated: Int, deleted: Int) {
        let batch = try await service.workouts(after: defaults.data(forKey: HealthDefaults.workoutAnchor))
        var added = 0, updated = 0, deleted = 0
        // One fetch for the whole batch (a first import brings years of workouts), not one per workout.
        let hkUuids = batch.added.map { $0.uuid.uuidString.lowercased() } + batch.deleted.map { $0.uuidString.lowercased() }
        var rows = try activities(hkUuids: hkUuids)
        for workout in batch.added {
            let hk = workout.uuid.uuidString.lowercased()
            if let existing = rows[hk] {
                if existing.update(from: workout) {
                    existing.touch()
                    updated += 1
                }
            } else {
                let activity = ImportedActivity(
                    id: UUIDv7.make(), hkUuid: hk, type: workout.type.rawValue,
                    startedAt: workout.start, endedAt: workout.end,
                    distanceM: workout.distanceM, hrAvg: workout.hrAvg, hrMax: workout.hrMax,
                    ascentM: workout.ascentM, descentM: workout.descentM, meta: workout.meta?.jsonValue
                )
                context.insert(activity)
                rows[hk] = activity   // a workout delivered twice in one batch updates the row just inserted
                added += 1
            }
        }
        for uuid in batch.deleted {
            if let existing = rows[uuid.uuidString.lowercased()], existing.deletedAt == nil {
                existing.deletedAt = .now
                existing.touch()
                deleted += 1
            }
        }
        try context.save()
        if let anchor = batch.newAnchor { defaults.set(anchor, forKey: HealthDefaults.workoutAnchor) }
        return (added, updated, deleted)
    }

    /// Adds Health weigh-ins as body_measurements (source healthkit). Deletions in Health are not mirrored:
    /// body_measurements has no HealthKit id to match on; the user deletes a wrong entry in Eddy.
    func importBodyMass() async throws -> Int {
        let batch = try await service.bodyMass(after: defaults.data(forKey: HealthDefaults.bodyMassAnchor))
        let existing = try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.kind == "weight" && $0.source == "healthkit" }
        ))
        var seen = Set(existing.map { Self.weightKey(at: $0.at, kg: $0.value) })
        var added = 0
        for sample in batch.added {
            let key = Self.weightKey(at: sample.at, kg: sample.kg)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            context.insert(BodyMeasurement(id: UUIDv7.make(), kind: "weight", value: sample.kg, unit: "kg", source: "healthkit", at: sample.at))
            added += 1
        }
        try context.save()
        if let anchor = batch.newAnchor { defaults.set(anchor, forKey: HealthDefaults.bodyMassAnchor) }
        return added
    }

    /// Fills birth year and sex only when unset; keeps hr_rest in step with Health unless the user turned that off.
    /// Leaves a placeholder row alone (a fresh install before its first download): what is unset there may be set on the
    /// server. A later run fills in what the real row lacks.
    func importProfile() async throws -> Bool {
        guard let settings = try context.fetch(FetchDescriptor<UserSettings>()).first, !settings.isPlaceholder else { return false }
        let profile = try await service.profile()
        var changed = false
        if settings.birthYear == nil, let year = profile.birthYear {
            settings.birthYear = year
            changed = true
        }
        if settings.sex == nil, let sex = profile.sex {
            settings.sex = sex
            changed = true
        }
        let useHealthRestingHR = defaults.object(forKey: HealthDefaults.useHealthRestingHR) as? Bool ?? true
        if useHealthRestingHR, let resting = try await service.latestRestingHeartRate() {
            let rounded = resting.rounded()
            if settings.hrRest.map({ abs($0 - rounded) >= 1 }) ?? true {
                settings.hrRest = rounded
                changed = true
            }
        }
        if changed {
            settings.touch()
            try context.save()
        }
        return changed
    }

    /// The row for each HealthKit workout among `hkUuids`, in one fetch. After a sync merge (Task 11) a local-only
    /// tombstone can share the hk_uuid with the server's live row, so the live row wins.
    private func activities(hkUuids: [String]) throws -> [String: ImportedActivity] {
        let unique = Array(Set(hkUuids))
        var byUuid: [String: ImportedActivity] = [:]
        // In chunks, well under SQLite's bound-variable limit.
        for start in stride(from: 0, to: unique.count, by: Self.lookupChunk) {
            let wanted = Array(unique[start..<min(start + Self.lookupChunk, unique.count)])
            activityFetches += 1
            let rows = try context.fetch(FetchDescriptor<ImportedActivity>(predicate: #Predicate { wanted.contains($0.hkUuid) }))
            for row in rows {
                if let kept = byUuid[row.hkUuid], kept.deletedAt == nil || row.deletedAt != nil { continue }
                byUuid[row.hkUuid] = row
            }
        }
        return byUuid
    }

    private static func weightKey(at: Date, kg: Double) -> String {
        "\(Int(at.timeIntervalSince1970.rounded()))|\(Int((kg * 100).rounded()))"
    }
}

extension ImportedActivity {
    /// Copies HealthKit-owned fields. Never touches `intensityOverride`, and keeps an earlier descent when a later
    /// delivery has none (routes are only read for recent workouts). Returns true when something changed.
    func update(from workout: HealthWorkout) -> Bool {
        var changed = false
        func assign<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<ImportedActivity, T>, _ value: T) {
            if self[keyPath: keyPath] != value {
                self[keyPath: keyPath] = value
                changed = true
            }
        }
        assign(\.type, workout.type.rawValue)
        assign(\.startedAt, workout.start)
        assign(\.endedAt, workout.end)
        assign(\.distanceM, workout.distanceM)
        assign(\.hrAvg, workout.hrAvg)
        assign(\.hrMax, workout.hrMax)
        assign(\.ascentM, workout.ascentM)
        if let descent = workout.descentM { assign(\.descentM, descent) }
        if let meta = workout.meta?.jsonValue, meta != self.meta { setMeta(meta); changed = true }
        return changed
    }
}
