import Foundation
import SwiftData

/// Reference table `muscles`. Read-only on the device; loaded by ReferenceLoader.
@Model
final class Muscle {
    @Attribute(.unique) var id: String
    var name: String
    var region: String
    /// Body map region ids, "<front|back>:<region>" (column `musclemap_ids`, named before Eddy drew its own map).
    var musclemapIds: [String]
    var tauH: Double
    var capacityC: Double
    var weeklyTargetMin: Double
    var weeklyTargetMax: Double
    var refVersion: Int

    init(id: String, name: String, region: String, musclemapIds: [String] = [], tauH: Double = 30,
         capacityC: Double = 8, weeklyTargetMin: Double = 10, weeklyTargetMax: Double = 20, refVersion: Int = 0) {
        self.id = id; self.name = name; self.region = region; self.musclemapIds = musclemapIds
        self.tauH = tauH; self.capacityC = capacityC; self.weeklyTargetMin = weeklyTargetMin
        self.weeklyTargetMax = weeklyTargetMax; self.refVersion = refVersion
    }

    /// Upserts reference rows in one pass (one fetch for all existing rows).
    static func upsert(rows: [Row], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Muscle>())
        var byId = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            let id = try row.requireString("id")
            let m = byId[id] ?? {
                let m = Muscle(id: id, name: id, region: "upper")
                context.insert(m)
                byId[id] = m
                return m
            }()
            m.name = row.string("name") ?? id
            m.region = row.string("region") ?? "upper"
            m.musclemapIds = row.json("musclemap_ids", as: [String].self) ?? []
            m.tauH = row.double("tau_h") ?? 30
            m.capacityC = row.double("capacity_c") ?? 8
            m.weeklyTargetMin = row.double("weekly_target_min") ?? 10
            m.weeklyTargetMax = row.double("weekly_target_max") ?? 20
            m.refVersion = row.int("ref_version") ?? 0
        }
    }
}

extension MuscleMapping {
    init(_ muscle: Muscle) {
        self.init(id: muscle.id, name: muscle.name, regionIds: muscle.musclemapIds)
    }
}
