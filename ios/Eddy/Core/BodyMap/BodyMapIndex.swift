/// Parses region ids ("<front|back>:<region>") and answers "which regions get which colour",
/// "which canonical muscles did the user tap" and "which regions show the selected muscles".
struct BodyMapIndex: Equatable, Sendable {
    /// side → region → canonical muscle ids (in input order)
    private var musclesByRegion: [BodyMapSide: [String: [String]]] = [:]
    /// side → muscle → regions
    private var regionsByMuscle: [BodyMapSide: [String: [String]]] = [:]

    init(muscles: [MuscleMapping]) {
        for m in muscles {
            var drawn = m.regionIds.compactMap(Self.parse)
            // MuscleMap-era ids (a device that has not synced reference v12 yet): use the region
            // named after the muscle, so the map never goes blank.
            if drawn.isEmpty {
                drawn = BodyMapSide.allCases.filter { BodyMapArt.regionIds(for: $0).contains(m.id) }.map { ($0, m.id) }
            }
            for (side, region) in drawn {
                musclesByRegion[side, default: [:]][region, default: []].append(m.id)
                regionsByMuscle[side, default: [:]][m.id, default: []].append(region)
            }
        }
    }

    /// "front:front_delts" → (.front, "front_delts"); nil for an unknown view or a region that view doesn't draw.
    static func parse(_ id: String) -> (BodyMapSide, String)? {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let side = BodyMapSide(rawValue: parts[0]),
              BodyMapArt.regionIds(for: side).contains(parts[1]) else { return nil }
        return (side, parts[1])
    }

    /// Region → recovery % to paint. A region shared by several muscles shows the least recovered one.
    func fills(side: BodyMapSide, recovery: [String: Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (region, ids) in musclesByRegion[side] ?? [:] {
            if let worst = ids.compactMap({ recovery[$0] }).min() { out[region] = worst }
        }
        return out
    }

    /// Canonical muscles drawn by a region.
    func muscles(inRegion region: String, side: BodyMapSide) -> [String] {
        musclesByRegion[side]?[region] ?? []
    }

    /// Regions on `side` that show any of `muscleIds`.
    func regions(of muscleIds: [String], side: BodyMapSide) -> Set<String> {
        Set(muscleIds.flatMap { regionsByMuscle[side]?[$0] ?? [] })
    }
}
