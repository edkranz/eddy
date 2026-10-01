import MuscleMap

/// Parses musclemap_ids ("<front|back>:<MuscleMap.Muscle rawValue>") and answers
/// "which regions get which colour" and "which canonical muscles did the user tap".
struct MuscleMapIndex: Sendable {
    /// side → MuscleMap raw value → canonical muscle ids (in input order)
    private(set) var regions: [BodyMapSide: [String: [String]]] = [:]

    init(muscles: [MuscleMapping]) {
        for m in muscles {
            for raw in m.musclemapIds {
                guard let (side, region) = Self.parse(raw) else { continue }
                regions[side, default: [:]][region, default: []].append(m.id)
            }
        }
    }

    /// "front:front-deltoid" → (.front, "front-deltoid"); nil for an unknown side or MuscleMap id.
    static func parse(_ id: String) -> (BodyMapSide, String)? {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let side = BodyMapSide(rawValue: parts[0]),
              MuscleMap.Muscle(rawValue: parts[1]) != nil else { return nil }
        return (side, parts[1])
    }

    /// Region raw value → recovery % to paint. A shared region shows its LEAST recovered muscle.
    func fills(side: BodyMapSide, recovery: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (region, ids) in regions[side] ?? [:] {
            let values = ids.compactMap { recovery[$0] }
            if let worst = values.min() { out[region] = worst }
        }
        return out
    }

    /// Canonical muscles for a tapped region; sub-groups without their own mapping (e.g.
    /// "upper-chest") resolve to their MuscleMap parent ("chest").
    func canonicalMuscles(tappedRegion raw: String, side: BodyMapSide) -> [String] {
        let bySide = regions[side] ?? [:]
        if let ids = bySide[raw] { return ids }
        if let parent = MuscleMap.Muscle(rawValue: raw)?.parentGroup?.rawValue, let ids = bySide[parent] { return ids }
        return []
    }
}
