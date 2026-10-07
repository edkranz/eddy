import Foundation
import SwiftData

/// Table `equipment_profiles` (Gym / Home / Nothing).
@Model
final class EquipmentProfile {
    #Index<EquipmentProfile>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var name: String
    var equipment: [String]
    /// ISO weekdays 1 (Mon) … 7 (Sun) on which this profile is the default.
    var defaultWeekdays: [Int]
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, equipment: [String] = [], defaultWeekdays: [Int] = [],
         sort: Int = 0, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.equipment = equipment; self.defaultWeekdays = defaultWeekdays
        self.sort = sort; self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil
        self.serverSeq = 0; self.needsSync = needsSync
    }

    /// Whether everything an exercise needs is in this profile. Bodyweight (`[]`) always fits.
    func allows(_ required: [String]) -> Bool {
        Set(required).isSubset(of: Set(equipment))
    }

    static func find(id: UUID, in context: ModelContext) throws -> EquipmentProfile? {
        var d = FetchDescriptor<EquipmentProfile>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension EquipmentProfile: SyncRecord {
    static let tableName = "equipment_profiles"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["equipment"] = .array(equipment.map(JSONValue.string))
        row["default_weekdays"] = .array(defaultWeekdays.map { .number(Double($0)) })
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let p = existing ?? {
            let p = EquipmentProfile(id: id, name: "")
            context.insert(p)
            return p
        }()
        p.name = row.string("name") ?? ""
        p.equipment = row.json("equipment", as: [String].self) ?? []
        p.defaultWeekdays = row.json("default_weekdays", as: [Int].self) ?? []
        p.sort = row.int("sort") ?? 0
        p.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [EquipmentProfile] {
        try context.fetch(FetchDescriptor<EquipmentProfile>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [EquipmentProfile] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<EquipmentProfile>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
