import Foundation
import SwiftData

enum ActivityIntensity: String, CaseIterable, Identifiable, Sendable {
    case light, moderate, hard

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: "Light"
        case .moderate: "Moderate"
        case .hard: "Hard"
        }
    }
}

/// One workout imported from Apple Health (table `activities`, M6). HealthKit owns every field except
/// `intensityOverride`, which the user sets in History.
@Model
final class ImportedActivity {
    @Attribute(.unique) var id: UUID
    var hkUuid: String
    var type: String
    var startedAt: Date
    var endedAt: Date
    var distanceM: Double?
    var hrAvg: Double?
    var hrMax: Double?
    var ascentM: Double?
    var descentM: Double?
    var intensityOverride: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(
        id: UUID = UUIDv7.make(), hkUuid: String, type: String, startedAt: Date, endedAt: Date,
        distanceM: Double? = nil, hrAvg: Double? = nil, hrMax: Double? = nil,
        ascentM: Double? = nil, descentM: Double? = nil, intensityOverride: String? = nil,
        now: Date = .now
    ) {
        self.id = id
        self.hkUuid = hkUuid
        self.type = type
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.distanceM = distanceM
        self.hrAvg = hrAvg
        self.hrMax = hrMax
        self.ascentM = ascentM
        self.descentM = descentM
        self.intensityOverride = intensityOverride
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    static func find(id: UUID, in context: ModelContext) throws -> ImportedActivity? {
        var d = FetchDescriptor<ImportedActivity>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension ImportedActivity {
    var intensity: ActivityIntensity? { intensityOverride.flatMap(ActivityIntensity.init(rawValue:)) }

    var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }

    /// nil = "Auto" (the engine scores the session from HR or pace).
    func setIntensityOverride(_ value: ActivityIntensity?) {
        guard intensityOverride != value?.rawValue else { return }
        intensityOverride = value?.rawValue
        touch()
    }
}

extension ImportedActivity: SyncRecord {
    static let tableName = "activities"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["hk_uuid"] = .string(hkUuid)
        row["type"] = .string(type)
        row["started_at"] = .from(startedAt)
        row["ended_at"] = .from(endedAt)
        row["distance_m"] = .from(distanceM)
        row["hr_avg"] = .from(hrAvg)
        row["hr_max"] = .from(hrMax)
        row["ascent_m"] = .from(ascentM)
        row["descent_m"] = .from(descentM)
        row["intensity_override"] = .from(intensityOverride)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let hk = try row.requireString("hk_uuid")
        let startedAt = try row.requireDate("started_at")
        let endedAt = try row.requireDate("ended_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }

        // A local row for the same HealthKit workout under another id (imported before the first pull after a
        // reinstall, or on a second iPhone): the server row wins (contracts §5 rule 3a); the local copy becomes a
        // local-only tombstone and its "duplicate" rejection is cleared. A user's override on it carries over.
        let duplicates = try context.fetch(FetchDescriptor<ImportedActivity>(predicate: #Predicate { $0.hkUuid == hk && $0.id != id }))
        var carriedOverride: String?
        for duplicate in duplicates where duplicate.deletedAt == nil {
            carriedOverride = carriedOverride ?? duplicate.intensityOverride
            duplicate.deletedAt = .now
            duplicate.needsSync = false
            if let rejection = try RejectedChange.find(table: tableName, id: duplicate.syncId, in: context) {
                context.delete(rejection)
            }
        }

        let target = existing ?? {
            let a = ImportedActivity(id: id, hkUuid: hk, type: "other", startedAt: startedAt, endedAt: endedAt)
            context.insert(a)
            return a
        }()
        target.hkUuid = hk
        target.type = row.string("type") ?? "other"
        target.startedAt = startedAt
        target.endedAt = endedAt
        target.distanceM = RowField.double(row, "distance_m")
        target.hrAvg = RowField.double(row, "hr_avg")
        target.hrMax = RowField.double(row, "hr_max")
        target.ascentM = RowField.double(row, "ascent_m")
        target.descentM = RowField.double(row, "descent_m")
        target.intensityOverride = row.string("intensity_override")
        target.applySyncColumns(row)

        if target.intensityOverride == nil, target.deletedAt == nil, let carriedOverride {
            target.intensityOverride = carriedOverride
            target.touch()
        }
    }

    static func fetchDirty(in context: ModelContext) throws -> [ImportedActivity] {
        try context.fetch(FetchDescriptor<ImportedActivity>(predicate: #Predicate { $0.needsSync }))
    }
}
