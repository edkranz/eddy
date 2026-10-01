import Testing
@testable import Eddy

struct RecoveryColorTests {
    @Test func stops() {
        #expect(RecoveryColor.rgb(for: 0) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: 60) == RecoveryColor.amber)
        #expect(RecoveryColor.rgb(for: 90) == RecoveryColor.green)
        #expect(RecoveryColor.rgb(for: 100) == RecoveryColor.green)
    }

    @Test func interpolatesAndClamps() {
        let mid = RecoveryColor.rgb(for: 30) // halfway red→amber
        #expect(abs(mid.r - (0.898 + 0.961) / 2) < 1e-9)
        #expect(abs(mid.g - (0.282 + 0.647) / 2) < 1e-9)
        #expect(RecoveryColor.rgb(for: -5) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: .nan) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: 250) == RecoveryColor.green)
    }

    @Test func labels() {
        #expect(RecoveryColor.label(for: 95) == "Ready")
        #expect(RecoveryColor.label(for: 75) == "Recovering")
        #expect(RecoveryColor.label(for: 40) == "Fatigued")
    }
}

struct MuscleMapIndexTests {
    // Subset of data/curated/muscles.json musclemap_ids.
    static let mappings = [
        MuscleMapping(id: "chest", musclemapIds: ["front:chest"]),
        MuscleMapping(id: "front_delts", musclemapIds: ["front:front-deltoid"]),
        MuscleMapping(id: "rear_delts", musclemapIds: ["back:deltoids"]),
        MuscleMapping(id: "side_delts", musclemapIds: ["front:deltoids"]),
        MuscleMapping(id: "lats", musclemapIds: ["back:upper-back"]),
        MuscleMapping(id: "upper_back", musclemapIds: ["back:upper-back"]),
        MuscleMapping(id: "calves", musclemapIds: ["front:calves", "back:calves"]),
        MuscleMapping(id: "bogus", musclemapIds: ["front:wings", "side:chest", "chest"]),
    ]

    @Test func parse() {
        #expect(MuscleMapIndex.parse("front:front-deltoid")! == (.front, "front-deltoid"))
        #expect(MuscleMapIndex.parse("back:upper-back")! == (.back, "upper-back"))
        #expect(MuscleMapIndex.parse("front:wings") == nil)
        #expect(MuscleMapIndex.parse("side:chest") == nil)
        #expect(MuscleMapIndex.parse("chest") == nil)
    }

    @Test func sharedRegionShowsLeastRecovered() {
        let index = MuscleMapIndex(muscles: Self.mappings)
        let fills = index.fills(side: .back, recovery: ["lats": 55, "upper_back": 91, "rear_delts": 80, "calves": 70])
        #expect(fills == ["upper-back": 55, "deltoids": 80, "calves": 70])
    }

    @Test func sameRegionIdDiffersBySide() {
        let index = MuscleMapIndex(muscles: Self.mappings)
        #expect(index.canonicalMuscles(tappedRegion: "deltoids", side: .front) == ["side_delts"])
        #expect(index.canonicalMuscles(tappedRegion: "deltoids", side: .back) == ["rear_delts"])
    }

    @Test func tappedSubGroupFallsBackToParent() {
        let index = MuscleMapIndex(muscles: Self.mappings)
        #expect(index.canonicalMuscles(tappedRegion: "upper-chest", side: .front) == ["chest"])
        #expect(index.canonicalMuscles(tappedRegion: "upper-back", side: .back) == ["lats", "upper_back"])
        #expect(index.canonicalMuscles(tappedRegion: "tibialis", side: .front) == [])
    }

    @Test func musclesWithoutDataAreNotPainted() {
        let index = MuscleMapIndex(muscles: Self.mappings)
        #expect(index.fills(side: .front, recovery: [:]).isEmpty)
    }
}
