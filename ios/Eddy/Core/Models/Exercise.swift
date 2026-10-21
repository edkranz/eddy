import Foundation
import SwiftData

/// Table `exercises`. `userId == nil` means a global reference row (read-only);
/// otherwise a custom exercise that syncs like any user row.
@Model
final class Exercise {
    #Index<Exercise>([\.needsSync])
    @Attribute(.unique) var id: String
    var userId: String?
    var name: String
    var source: String
    var category: String
    /// Required equipment (JSON array). Empty means bodyweight.
    var equipment: [String]
    /// Other sets of equipment that do the exercise instead (JSON `string[][]`; an empty set means bodyweight).
    /// The default lets SwiftData add the column to stores created before contract 6.
    var equipmentAlternatives: [[String]] = []
    var mechanic: String?
    var force: String?
    var level: String?
    var instructions: [String]
    var trackingType: String
    var bwFactor: Double?
    var eccentricHeavy: Bool
    var straightArm: Bool
    var muscles: [ExerciseMuscle]
    var media: [MediaItem]
    var aliases: [String]
    var refVersion: Int?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: String, userId: String? = nil, name: String, source: String = "custom",
         category: ExerciseCategory = .strength, equipment: [String] = [],
         mechanic: String? = nil, force: String? = nil, level: String? = nil, instructions: [String] = [],
         trackingType: TrackingType = .weightReps, bwFactor: Double? = nil, eccentricHeavy: Bool = false,
         straightArm: Bool = false, muscles: [ExerciseMuscle] = [], media: [MediaItem] = [],
         aliases: [String] = [], refVersion: Int? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         deletedAt: Date? = nil, serverSeq: Int = 0, needsSync: Bool = false) {
        self.id = id; self.userId = userId; self.name = name; self.source = source
        self.category = category.rawValue; self.equipment = equipment; self.mechanic = mechanic
        self.force = force; self.level = level; self.instructions = instructions
        self.trackingType = trackingType.rawValue; self.bwFactor = bwFactor
        self.eccentricHeavy = eccentricHeavy; self.straightArm = straightArm; self.muscles = muscles
        self.media = media; self.aliases = aliases; self.refVersion = refVersion
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = deletedAt
        self.serverSeq = serverSeq; self.needsSync = needsSync
    }

    var isCustom: Bool { userId != nil || source == "custom" }
    var tracking: TrackingType { TrackingType(rawValue: trackingType) ?? .weightReps }
    var categoryKind: ExerciseCategory { ExerciseCategory(rawValue: category) ?? .strength }
    /// Whether the exercise can be done with `available` equipment (the backend's `isDoable`): bodyweight always;
    /// otherwise its `equipment` set, or any alternative set, must be inside `available`. An empty alternative set
    /// means bodyweight, and the bodyweight spellings ("body only", "none", ...) need nothing. `other` is an ordinary
    /// item.
    func isDoable(with available: Set<String>) -> Bool {
        EquipmentCatalog.isDoable(equipment: equipment, alternatives: equipmentAlternatives, available: available)
    }

    var primaryMuscleIds: [String] { muscles.filter { $0.role == .primary }.map(\.muscleId) }
    var secondaryMuscleIds: [String] { muscles.filter { $0.role == .secondary }.map(\.muscleId) }

    static func find(id: String, in context: ModelContext) throws -> Exercise? {
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Names for `ids` in one fetch (a list of plans or routines, instead of one `find` per item). Missing ids are absent.
    static func names(for ids: some Sequence<String>, in context: ModelContext) -> [String: String] {
        let list = Array(Set(ids))
        guard !list.isEmpty else { return [:] }
        let rows = (try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { list.contains($0.id) }))) ?? []
        return Dictionary(rows.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// What a row of exercises shows for each of `ids` (name, thumbnail, tracking), in one fetch: a routine's or a plan's
    /// rows, instead of one `find` per row per render. Missing ids are absent.
    static func cards(for ids: some Sequence<String>, in context: ModelContext) -> [String: ExerciseCard] {
        let list = Array(Set(ids))
        guard !list.isEmpty else { return [:] }
        let rows = (try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { list.contains($0.id) }))) ?? []
        return Dictionary(rows.map { ($0.id, ExerciseCard(name: $0.name, thumbnail: ExerciseThumbnail.url(for: $0.media),
                                                          tracking: $0.tracking, equipment: $0.equipment)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Copies every non-sync column from a wire row.
    /// Tolerant decoding: JSON columns may arrive as JSON values or JSON strings, and
    /// `instructions` may be a string or an array of strings.
    func update(from row: Row) {
        userId = row.string("user_id")
        name = row.string("name") ?? name
        source = row.string("source") ?? source
        category = row.string("category") ?? category
        if let list = row.json("equipment", as: [String].self) {
            equipment = list
        } else if let single = row.string("equipment") {
            equipment = single == "body only" ? [] : [single]
        }
        equipmentAlternatives = row.json("equipment_alternatives", as: [[String]].self) ?? []
        mechanic = row.string("mechanic")
        force = row.string("force")
        level = row.string("level")
        if let list = row.json("instructions", as: [String].self) {
            instructions = list
        } else if let text = row.string("instructions") {
            instructions = text.split(separator: "\n").map(String.init)
        }
        trackingType = row.string("tracking_type") ?? trackingType
        bwFactor = row.double("bw_factor")
        eccentricHeavy = row.bool("eccentric_heavy") ?? false
        straightArm = row.bool("straight_arm") ?? false
        muscles = row.json("muscles", as: [ExerciseMuscle].self) ?? []
        media = MediaItem.decodeList(row["media"])
        aliases = row.json("aliases", as: [String].self) ?? []
        refVersion = row.int("ref_version")
    }

    /// Reference rows from /v1/reference or the bundled reference.json. Always overwrite; never dirty.
    static func upsertReference(rows: [Row], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.userId == nil }))
        var byId = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            let id = try row.requireString("id")
            let ex = byId[id] ?? {
                let ex = Exercise(id: id, name: id, source: "free-exercise-db")
                context.insert(ex)
                byId[id] = ex
                return ex
            }()
            ex.update(from: row)
            ex.userId = nil
            ex.applySyncColumns(row)
        }
    }
}

extension Exercise: SyncRecord {
    static let tableName = "exercises"
    var syncId: String { id }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["source"] = .string(source)
        row["category"] = .string(category)
        row["equipment"] = .array(equipment.map(JSONValue.string))
        row["equipment_alternatives"] = .array(equipmentAlternatives.map { .array($0.map(JSONValue.string)) })
        row["mechanic"] = .from(mechanic)
        row["force"] = .from(force)
        row["level"] = .from(level)
        row["instructions"] = .array(instructions.map(JSONValue.string))
        row["tracking_type"] = .string(trackingType)
        row["bw_factor"] = .from(bwFactor)
        row["eccentric_heavy"] = .bool(eccentricHeavy)
        row["straight_arm"] = .bool(straightArm)
        row["muscles"] = (try? JSONValue.encode(muscles)) ?? .array([])
        row["media"] = (try? JSONValue.encode(media)) ?? .array([])
        row["aliases"] = .array(aliases.map(JSONValue.string))
        row["ref_version"] = .from(refVersion)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireString("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try SyncPagePrefetch.existing(id) { try find(id: id, in: context) }
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let ex = existing ?? {
            let ex = Exercise(id: id, name: id)
            context.insert(ex)
            return ex
        }()
        ex.update(from: row)
        ex.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Exercise] {
        try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.needsSync }))
    }

    /// The local rows among `syncIds` in one fetch (a sync page's prefetch).
    static func rows(syncIds: [String], in context: ModelContext) throws -> [Exercise] {
        try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { syncIds.contains($0.id) }))
    }
}

/// An exercise as a list row shows it (`Exercise.cards`): a value, so a view can keep it across redraws.
struct ExerciseCard: Equatable {
    var name: String
    var thumbnail: URL?
    var tracking: TrackingType
    /// Its required equipment: a hold or carry with equipment is loaded (`SetTable.showsWeight`).
    var equipment: [String] = []
}
