import Foundation
import SwiftData

/// Table `workouts`. `endedAt == nil` on an app workout means it is in progress; in-progress
/// workouts (and their exercises and sets) are held back from sync until finished.
/// Imported workouts are never in progress, whatever their `endedAt`.
@Model
final class Workout {
    #Index<Workout>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var name: String
    var startedAt: Date
    var endedAt: Date?
    var routineId: UUID?
    var plannedWorkoutId: UUID?
    var equipmentProfileId: UUID?
    var source: String
    var notes: String?
    var externalRef: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, startedAt: Date = .now, endedAt: Date? = nil,
         routineId: UUID? = nil, equipmentProfileId: UUID? = nil, source: String = "app",
         notes: String? = nil, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.startedAt = startedAt; self.endedAt = endedAt
        self.routineId = routineId; self.plannedWorkoutId = nil; self.equipmentProfileId = equipmentProfileId
        self.source = source; self.notes = notes; self.externalRef = nil; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    var isInProgress: Bool { endedAt == nil && deletedAt == nil && !isImported }

    /// Imported history (e.g. Hevy). Its sets have no `completedAt` because the export has no
    /// per-set tick time, but every one of them was performed, so they count as logged.
    var isImported: Bool { source != "app" }

    static func find(id: UUID, in context: ModelContext) throws -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The in-progress workout, if any (at most one is expected). Only app workouts can be live.
    static func active(in context: ModelContext) throws -> Workout? {
        var d = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt == nil && $0.deletedAt == nil && $0.source == "app" },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Finished, non-deleted workouts, newest first.
    static func recentFinished(limit: Int, in context: ModelContext) throws -> [Workout] {
        var d = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = limit
        return try context.fetch(d)
    }
}

extension Workout: SyncRecord {
    static let tableName = "workouts"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["started_at"] = .from(startedAt)
        row["ended_at"] = .from(endedAt)
        row["routine_id"] = .from(routineId)
        row["planned_workout_id"] = .from(plannedWorkoutId)
        row["equipment_profile_id"] = .from(equipmentProfileId)
        row["source"] = .string(source)
        row["notes"] = .from(notes)
        row["external_ref"] = .from(externalRef)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let w = existing ?? {
            let w = Workout(id: id, name: "")
            context.insert(w)
            return w
        }()
        w.name = row.string("name") ?? ""
        w.startedAt = row.date("started_at") ?? w.startedAt
        w.endedAt = row.date("ended_at")
        w.routineId = row.uuid("routine_id")
        w.plannedWorkoutId = row.uuid("planned_workout_id")
        w.equipmentProfileId = row.uuid("equipment_profile_id")
        w.source = row.string("source") ?? "app"
        w.notes = row.string("notes")
        w.externalRef = row.string("external_ref")
        // An import with no end time (older Hevy imports with an empty end_time) is finished history,
        // not a live workout: treat it as ending when it started.
        if w.isImported && w.endedAt == nil { w.endedAt = w.startedAt }
        w.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Workout] {
        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [Workout] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
