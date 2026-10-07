import Foundation
import SwiftData

enum GTGSetStatus: String, Codable, Sendable {
    case done
    case skipped
}

/// One grease-the-groove prompt answered (table `gtg_sets`, M8). A skip is stored with `reps` 0.
@Model
final class GTGSet {
    #Index<GTGSet>([\.at], [\.programId], [\.needsSync])
    @Attribute(.unique) var id: UUID
    var programId: UUID
    var exerciseId: String
    var reps: Int
    var status: String               // GTGSetStatus raw value
    var at: Date
    /// Notifications §9.3: the scheduled instant of the prompt this set answers; nil for sets logged from Today, the
    /// GTG Live Activity, MCP or a retry. The server keeps one row per (program, prompt) across devices.
    var promptAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), programId: UUID, exerciseId: String, reps: Int,
         status: GTGSetStatus, at: Date, promptAt: Date? = nil, now: Date = .now) {
        self.id = id
        self.programId = programId
        self.exerciseId = exerciseId
        self.reps = reps
        self.status = status.rawValue
        self.at = at
        self.promptAt = promptAt
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var statusValue: GTGSetStatus { GTGSetStatus(rawValue: status) ?? .done }

    static func find(id: UUID, in context: ModelContext) throws -> GTGSet? {
        var d = FetchDescriptor<GTGSet>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension GTGSet: SyncRecord {
    static let tableName = "gtg_sets"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["program_id"] = .from(programId)
        row["exercise_id"] = .string(exerciseId)
        row["reps"] = .from(reps)
        row["status"] = .string(status)
        row["at"] = .from(at)
        row["prompt_at"] = .from(promptAt)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let programId = try row.requireUUID("program_id")
        let at = try row.requireDate("at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let target = existing ?? {
            let s = GTGSet(id: id, programId: programId, exerciseId: "", reps: 0, status: .done, at: at, now: incoming)
            context.insert(s)
            return s
        }()
        target.programId = programId
        target.exerciseId = row.string("exercise_id") ?? target.exerciseId
        target.reps = RowField.int(row, "reps") ?? target.reps
        target.status = row.string("status") ?? target.status
        target.at = at
        target.promptAt = row.date("prompt_at")
        target.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [GTGSet] {
        try context.fetch(FetchDescriptor<GTGSet>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [GTGSet] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<GTGSet>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
