import Foundation
import SwiftData

/// Table `body_measurements` (spec §5). `value` is stored in `unit`: kg (weight), cm (lengths) or % (body_fat).
@Model
final class BodyMeasurement {
    #Index<BodyMeasurement>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var kind: String
    var value: Double
    var unit: String
    var source: String
    var at: Date
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), kind: String, value: Double, unit: String, source: String = "manual",
         at: Date, now: Date = .now) {
        self.id = id; self.kind = kind; self.value = value; self.unit = unit; self.source = source; self.at = at
        self.createdAt = now; self.updatedAt = now; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = true
    }

    static func find(id: UUID, in context: ModelContext) throws -> BodyMeasurement? {
        var d = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The latest live weigh-in, as one row: Today, Fuel and Settings only read the newest, and a Health import can
    /// bring years of daily weigh-ins that each `@Query` would otherwise load (and reload on every save).
    static var latestWeight: FetchDescriptor<BodyMeasurement> {
        var d = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.kind == "weight" && $0.deletedAt == nil },
                                                 sortBy: [SortDescriptor(\.at, order: .reverse)])
        d.fetchLimit = 1
        return d
    }
}

extension BodyMeasurement: SyncRecord {
    static let tableName = "body_measurements"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["kind"] = .string(kind)
        row["value"] = .number(value)
        row["unit"] = .string(unit)
        row["source"] = .string(source)
        row["at"] = .from(at)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id.wireString) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let m = existing ?? {
            let m = BodyMeasurement(id: id, kind: "", value: 0, unit: "", at: .distantPast)
            context.insert(m)
            return m
        }()
        m.kind = row.string("kind") ?? m.kind
        m.value = RowField.double(row, "value") ?? m.value
        m.unit = row.string("unit") ?? m.unit
        m.source = row.string("source") ?? m.source
        m.at = row.date("at") ?? m.at
        m.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [BodyMeasurement] {
        try context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [BodyMeasurement] {
        let ids = syncIds.compactMap(UUID.init(uuidString:))
        return try context.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { ids.contains($0.id) }))
    }
}
