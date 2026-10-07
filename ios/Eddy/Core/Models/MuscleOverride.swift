import Foundation
import SwiftData

/// Table `user_muscle_overrides` (00-contracts §4, 0003_recovery.sql). A nil field means "use the reference value".
/// The server validates and resolves overrides (engine/params.ts `resolveMuscleParams`); the app never computes recovery.
@Model
final class MuscleOverride {
    #Index<MuscleOverride>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var muscleId: String
    var tauH: Double?
    var capacityC: Double?
    var weeklyTargetMin: Double?
    var weeklyTargetMax: Double?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), muscleId: String, tauH: Double? = nil, capacityC: Double? = nil,
         weeklyTargetMin: Double? = nil, weeklyTargetMax: Double? = nil, now: Date = .now) {
        self.id = id
        self.muscleId = muscleId
        self.tauH = tauH
        self.capacityC = capacityC
        self.weeklyTargetMin = weeklyTargetMin
        self.weeklyTargetMax = weeklyTargetMax
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    static func find(id: UUID, in context: ModelContext) throws -> MuscleOverride? {
        var d = FetchDescriptor<MuscleOverride>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension MuscleOverride: SyncRecord {
    static let tableName = "user_muscle_overrides"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["muscle_id"] = .string(muscleId)
        row["tau_h"] = .from(tauH)
        row["capacity_c"] = .from(capacityC)
        row["weekly_target_min"] = .from(weeklyTargetMin)
        row["weekly_target_max"] = .from(weeklyTargetMax)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let muscleId = try row.requireString("muscle_id")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let o = existing ?? {
            let o = MuscleOverride(id: id, muscleId: muscleId)
            context.insert(o)
            return o
        }()
        o.muscleId = muscleId
        o.tauH = RowField.double(row, "tau_h")
        o.capacityC = RowField.double(row, "capacity_c")
        o.weeklyTargetMin = RowField.double(row, "weekly_target_min")
        o.weeklyTargetMax = RowField.double(row, "weekly_target_max")
        o.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [MuscleOverride] {
        try context.fetch(FetchDescriptor<MuscleOverride>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [MuscleOverride] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<MuscleOverride>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
