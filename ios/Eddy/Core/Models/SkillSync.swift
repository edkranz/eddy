import Foundation
import SwiftData

// M5 synced tables, written with M1's `Row` helpers (`syncColumns`, `applySyncColumns`, `shouldApply`).

extension SkillGoal: SyncRecord {
    static let tableName = "user_skill_goals"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["skill_id"] = .string(skillId)
        row["current_step_id"] = .from(currentStepId)
        row["active"] = .bool(active)
        row["started_at"] = .from(startedAt)
        row["step_history"] = .array(stepHistory.map {
            .object(["step_id": .string($0.stepId), "at": .from($0.at)])
        })
        return row
    }

    static func find(id: UUID, in context: ModelContext) throws -> SkillGoal? {
        var d = FetchDescriptor<SkillGoal>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let goal = existing ?? {
            let g = SkillGoal(id: id, skillId: "", currentStepId: nil, startedAt: incoming)
            context.insert(g)
            return g
        }()
        goal.skillId = row.string("skill_id") ?? goal.skillId
        goal.currentStepId = row.string("current_step_id")
        goal.active = row.bool("active") ?? true
        goal.startedAt = row.date("started_at") ?? goal.startedAt
        // JSON columns arrive as real JSON (or, tolerated, as a JSON string).
        if let entries = row.json("step_history", as: [JSONValue].self) {
            goal.stepHistory = entries.compactMap { entry in
                guard let o = entry.objectValue, let stepId = o["step_id"]?.stringValue,
                      let at = o["at"]?.stringValue.flatMap(ISO8601.date(from:)) else { return nil }
                return SkillStepHistoryEntry(stepId: stepId, at: at)
            }
        }
        goal.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [SkillGoal] {
        try context.fetch(FetchDescriptor<SkillGoal>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [SkillGoal] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<SkillGoal>(predicate: #Predicate { ids.contains($0.id) }))
    }
}

extension SkillMeasurement: SyncRecord {
    static let tableName = "skill_measurements"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["skill_id"] = .string(skillId)
        row["step_id"] = .from(stepId)
        row["metric"] = .string(metric)
        row["value"] = .number(value)
        row["unit"] = .string(unit)
        row["at"] = .from(at)
        return row
    }

    static func find(id: UUID, in context: ModelContext) throws -> SkillMeasurement? {
        var d = FetchDescriptor<SkillMeasurement>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let at = row.date("at") ?? incoming
        let m = existing ?? {
            let m = SkillMeasurement(id: id, skillId: "", stepId: nil, metric: "", value: 0, unit: "", at: at)
            context.insert(m)
            return m
        }()
        m.skillId = row.string("skill_id") ?? m.skillId
        m.stepId = row.string("step_id")
        m.metric = row.string("metric") ?? m.metric
        m.value = RowField.double(row, "value") ?? m.value
        m.unit = row.string("unit") ?? m.unit
        m.at = at
        m.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [SkillMeasurement] {
        try context.fetch(FetchDescriptor<SkillMeasurement>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [SkillMeasurement] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<SkillMeasurement>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
