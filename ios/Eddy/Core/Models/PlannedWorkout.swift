import Foundation
import SwiftData

enum PlannedWorkoutStatus: String, Codable, Sendable, CaseIterable {
    case planned, started, done, skipped
}

/// One engine warning stored with a plan (`planned_workouts.engine_warnings`, contracts §7).
struct PlanWarning: Codable, Hashable, Sendable {
    let code: String
    let muscleId: String?
    let exerciseId: String?
    let message: String

    enum CodingKeys: String, CodingKey {
        case code, message
        case muscleId = "muscle_id"
        case exerciseId = "exercise_id"
    }
}

/// Table `planned_workouts` (0004_claude.sql). Claude writes plans on the server; the app shows them on Today and
/// changes `status` (started, done, skipped) and, from "Time and reminder…", `startTime` and `remindBeforeMin`.
/// The doc and warnings are stored as JSON bytes so they round-trip. Since 0016_plan_kinds.sql a plan is a strength
/// session, a run or a rest day (`kind`), and the doc's shape follows the kind (TemplateDoc, RunDoc or RestDoc).
@Model
final class PlannedWorkout {
    #Index<PlannedWorkout>([\.date], [\.status], [\.needsSync])
    @Attribute(.unique) var id: UUID
    /// Local date, YYYY-MM-DD.
    var date: String
    var name: String
    var status: String
    var createdBy: String
    var rationale: String?
    var equipmentProfileId: UUID?
    var variantGroup: String?
    /// The doc's JSON (TemplateDoc, RunDoc or RestDoc by `kind`), exactly as synced.
    var docData: Data
    /// [PlanWarning] JSON, exactly as synced.
    var engineWarningsData: Data
    /// Notifications §6.1 (0014_plan_start_time.sql): local "HH:MM" in the settings time zone, or nil (untimed: no
    /// reminder and no GTG hold).
    var startTime: String?
    /// Minutes before `startTime` for the reminder (0...1440), or nil. Requires `startTime`.
    var remindBeforeMin: Int?
    /// `PlanKind` raw value (0016_plan_kinds.sql). The default migrates rows stored by earlier builds as strength.
    var kind: String = PlanKind.strength.rawValue
    /// A run's matched Health activity (`activities.id`), set by the server's auto-match or by "Link to a run…".
    var activityId: String?
    /// The user linked or unlinked by hand (or marked the run done): the server's auto-match leaves the plan alone.
    var matchLocked: Bool = false
    /// Counts doc changes (migration 0027). The server keeps a stored doc whose `doc_rev` is higher than a pushed
    /// row's, so a stale phone cannot undo a coach edit; `editDoc` bumps it for the phone's own edits.
    var docRev: Int = 0
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool
    /// `templateDoc`/`doc` decoded once per `docData` (not stored).
    @Transient private var docMemo = TemplateDocMemo()
    /// `runDoc` decoded once per `docData` (not stored).
    @Transient private var runMemo = DecodedJSONMemo<RunDoc?>()
    /// `restDoc` decoded once per `docData` (not stored).
    @Transient private var restMemo = DecodedJSONMemo<RestDoc?>()
    /// `warnings` decoded once per `engineWarningsData` (not stored).
    @Transient private var warningsMemo = DecodedJSONMemo<[PlanWarning]>()

    init(
        id: UUID = UUIDv7.make(), date: String, name: String, status: PlannedWorkoutStatus = .planned,
        createdBy: String = "user", rationale: String? = nil, equipmentProfileId: UUID? = nil,
        variantGroup: String? = nil, docData: Data, engineWarningsData: Data = Data("[]".utf8),
        kind: PlanKind = .strength, createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.status = status.rawValue
        self.createdBy = createdBy
        self.rationale = rationale
        self.equipmentProfileId = equipmentProfileId
        self.variantGroup = variantGroup
        self.docData = docData
        self.engineWarningsData = engineWarningsData
        self.kind = kind.rawValue
        self.activityId = nil
        self.matchLocked = false
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = false
    }

    var statusValue: PlannedWorkoutStatus {
        get { PlannedWorkoutStatus(rawValue: status) ?? .planned }
        set { status = newValue.rawValue }
    }

    var warnings: [PlanWarning] {
        warningsMemo.value(for: engineWarningsData, fallback: [])
    }

    /// Decodes `warnings` made (tests).
    var warningsDecodes: Int { warningsMemo.decodes }

    /// The plan's kind, or nil for a kind this build doesn't know (such a plan is not shown).
    var kindValue: PlanKind? { PlanKind(rawValue: kind) }

    /// A strength plan's exercises; nil for runs and rest days (their docs are never decoded as a TemplateDoc).
    var templateDoc: TemplateDoc? {
        guard kindValue == .strength else { return nil }
        return docMemo.doc(for: docData)
    }

    /// A run plan's targets; nil for other kinds or a doc that isn't an object.
    var runDoc: RunDoc? {
        guard kindValue == .run else { return nil }
        return runMemo.value(for: docData, fallback: nil)
    }

    /// A rest day's note; nil for other kinds or a doc that isn't an object.
    var restDoc: RestDoc? {
        guard kindValue == .rest else { return nil }
        return restMemo.value(for: docData, fallback: nil)
    }

    /// Replaces a strength plan's doc with a local edit: bumps `docRev` and marks the row for sync.
    func editDoc(_ doc: TemplateDoc, at date: Date = .now) {
        docData = (try? JSONEncoder().encode(doc)) ?? docData
        docRev += 1
        touch(at: date)
    }

    /// A run matched to a Health activity (by the server or by hand).
    var isMatchedRun: Bool { kindValue == .run && activityId != nil }

    static func find(id: UUID, in context: ModelContext) throws -> PlannedWorkout? {
        var d = FetchDescriptor<PlannedWorkout>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension PlannedWorkout: SyncRecord {
    static let tableName = "planned_workouts"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["date"] = .string(date)
        row["name"] = .string(name)
        row["status"] = .string(status)
        row["created_by"] = .string(createdBy)
        row["rationale"] = .from(rationale)
        row["equipment_profile_id"] = .from(equipmentProfileId)
        row["variant_group"] = .from(variantGroup)
        row["doc"] = (try? JSONDecoder().decode(JSONValue.self, from: docData)) ?? .null
        row["engine_warnings"] = (try? JSONDecoder().decode(JSONValue.self, from: engineWarningsData)) ?? .array([])
        row["start_time"] = .from(startTime)
        row["remind_before_min"] = .from(remindBeforeMin)
        row["kind"] = .string(kind)
        row["activity_id"] = .from(activityId)
        row["match_locked"] = .number(matchLocked ? 1 : 0)   // an INTEGER 0/1 column, not a bool column
        row["doc_rev"] = .from(docRev)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        // JSON columns arrive as real JSON (or, tolerated, as a JSON string); keep the exact bytes.
        let docData = row.json("doc", as: JSONValue.self).flatMap { try? JSONEncoder().encode($0) }
        let p = existing ?? {
            let p = PlannedWorkout(id: id, date: "", name: "", docData: docData ?? Data("null".utf8))
            context.insert(p)
            return p
        }()
        p.date = row.string("date") ?? p.date
        p.name = row.string("name") ?? p.name
        p.status = row.string("status") ?? p.status
        p.createdBy = row.string("created_by") ?? p.createdBy
        p.rationale = row.string("rationale")
        p.equipmentProfileId = row.uuid("equipment_profile_id")
        p.variantGroup = row.string("variant_group")
        if let docData { p.docData = docData }
        p.engineWarningsData = row.json("engine_warnings", as: JSONValue.self).flatMap { try? JSONEncoder().encode($0) }
            ?? Data("[]".utf8)
        // A row from a server without these columns leaves them alone.
        if let v = row["start_time"] { p.startTime = v.stringValue }
        if let v = row["remind_before_min"] { p.remindBeforeMin = v.intValue }
        // 0016_plan_kinds.sql: a server without these columns sends strength plans only.
        if let v = row["kind"] { p.kind = v.stringValue ?? PlanKind.strength.rawValue }
        if let v = row["activity_id"] { p.activityId = v.stringValue }
        if let v = row["match_locked"] { p.matchLocked = v.boolValue ?? false }
        // 0027_plan_doc_rev.sql: a server without the column leaves the revision alone.
        if let v = row["doc_rev"] { p.docRev = v.intValue ?? 0 }
        p.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [PlannedWorkout] {
        try context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [PlannedWorkout] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<PlannedWorkout>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
