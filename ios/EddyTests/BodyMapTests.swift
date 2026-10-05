import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Eddy

private func distance(_ x: RecoveryColor.RGB, _ y: RecoveryColor.RGB) -> Double {
    abs(x.r - y.r) + abs(x.g - y.g) + abs(x.b - y.b)
}

private func distance(_ p: CGPoint, _ q: CGPoint) -> CGFloat {
    abs(p.x - q.x) + abs(p.y - q.y)
}

struct RecoveryColorTests {
    @Test func stops() {
        #expect(RecoveryColor.rgb(for: 0) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: 60) == RecoveryColor.amber)
        #expect(RecoveryColor.rgb(for: 90) == RecoveryColor.green)
        #expect(RecoveryColor.rgb(for: 100) == RecoveryColor.green)
    }

    @Test func clamps() {
        #expect(RecoveryColor.rgb(for: -5) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: .nan) == RecoveryColor.red)
        #expect(RecoveryColor.rgb(for: 250) == RecoveryColor.green)
    }

    @Test func okLabRoundTrips() {
        for c in [RecoveryColor.red, RecoveryColor.amber, RecoveryColor.green] {
            #expect(distance(RecoveryColor.OKLab(c).rgb, c) < 1e-6)
        }
    }

    /// Interpolating in OKLCH keeps the in-between colours as vivid as the stops; plain sRGB mixing goes muddy.
    @Test func blendsInOKLabSoMidpointsStayVivid() {
        let mid = RecoveryColor.rgb(for: 75) // halfway amber → green
        let srgbMid = RecoveryColor.RGB(r: (RecoveryColor.amber.r + RecoveryColor.green.r) / 2,
                                        g: (RecoveryColor.amber.g + RecoveryColor.green.g) / 2,
                                        b: (RecoveryColor.amber.b + RecoveryColor.green.b) / 2)
        #expect(mid != srgbMid)
        let amberChroma = RecoveryColor.OKLab(RecoveryColor.amber).chroma
        let greenChroma = RecoveryColor.OKLab(RecoveryColor.green).chroma
        #expect(RecoveryColor.OKLab(mid).chroma > RecoveryColor.OKLab(srgbMid).chroma)
        #expect(RecoveryColor.OKLab(mid).chroma >= min(amberChroma, greenChroma) - 0.005)
        let expected = RecoveryColor.OKLab.mix(RecoveryColor.OKLab(RecoveryColor.amber),
                                               RecoveryColor.OKLab(RecoveryColor.green), 0.5, lightness: 0.25).rgb
        #expect(abs(mid.g - expected.g) < 1e-9)
    }

    @Test func rampIsContinuous() {
        var previous = RecoveryColor.rgb(for: 0)
        for pct in stride(from: 0.5, through: 100, by: 0.5) {
            let c = RecoveryColor.rgb(for: pct)
            #expect(distance(c, previous) < 0.05)
            previous = c
        }
    }

    @Test func labels() {
        #expect(RecoveryColor.label(for: 95) == "Ready")
        #expect(RecoveryColor.label(for: 75) == "Recovering")
        #expect(RecoveryColor.label(for: 40) == "Fatigued")
    }
}

struct BodyMapPathParserTests {
    @Test func parsesAbsoluteMoveLineCurveClose() throws {
        let path = try #require(BodyMapPathParser.parse("M 0 0 L 10 0 C 12 4 12 6 10 10 L 0 10 Z"))
        #expect(path.contains(CGPoint(x: 5, y: 5)))
        #expect(path.contains(CGPoint(x: 11, y: 5)))
        #expect(!path.contains(CGPoint(x: 15, y: 5)))
        #expect(path.boundingRect.minX == 0 && path.boundingRect.maxY == 10)
    }

    @Test func parsesSeveralSubpathsAndNegativeDecimals() throws {
        let path = try #require(BodyMapPathParser.parse("M -1.5 -1.5 L 1.5 -1.5 L 1.5 1.5 Z M 10 10 L 12 10 L 12 12 Z"))
        #expect(path.contains(CGPoint(x: 0, y: 0)))
        #expect(path.contains(CGPoint(x: 11.8, y: 10.5)))
    }

    @Test func rejectsMalformedData() {
        #expect(BodyMapPathParser.parse("") == nil)
        #expect(BodyMapPathParser.parse("M 0") == nil)
        #expect(BodyMapPathParser.parse("M 0 0 Q 1 1 2 2") == nil) // only M/L/C/Z are generated
        #expect(BodyMapPathParser.parse("L 0 0 Z") == nil)          // must start with a move
    }
}

struct BodyMapArtworkTests {
    static let canonical = [
        "chest", "front_delts", "side_delts", "rear_delts", "serratus", "lats", "upper_back", "traps", "lower_back",
        "neck", "biceps", "triceps", "forearms", "abs", "obliques", "hip_flexors", "glutes", "quads", "hamstrings",
        "adductors", "abductors", "calves",
    ]

    @Test func everyGeneratedPathParses() {
        for side in BodyMapSide.allCases {
            let art = BodyMapArt.art(for: side)
            #expect(BodyMapPathParser.parse(art.silhouette) != nil)
            #expect(art.inactive.isEmpty || BodyMapPathParser.parse(art.inactive) != nil)
            #expect(BodyMapPathParser.parse(art.details) != nil)
            for r in art.regions { #expect(BodyMapPathParser.parse(r.path) != nil, "\(side):\(r.id)") }
        }
    }

    /// Region coverage: each of the 22 canonical muscles is drawn on at least one view, as its own region.
    @Test func everyCanonicalMuscleHasARegion() {
        let drawn = Set(BodyMapSide.allCases.flatMap { side in BodyMapFigure.figure(side).regions.map(\.id) })
        #expect(drawn == Set(Self.canonical))
        #expect(BodyMapFigure.front.regions.map(\.id).contains("front_delts"))
        #expect(BodyMapFigure.back.regions.map(\.id).contains("rear_delts"))
        #expect(BodyMapFigure.back.regions.map(\.id).contains("lats"))
        #expect(BodyMapFigure.back.regions.map(\.id).contains("upper_back"))
        #expect(BodyMapFigure.back.regions.map(\.id).contains("abductors"))
    }

    /// Paired muscles are drawn on both sides of the body, and every region lies inside the silhouette.
    @Test func regionsAreBilateralAndInsideTheBody() {
        let mid = BodyMapArt.artworkSize.width / 2
        for side in BodyMapSide.allCases {
            let figure = BodyMapFigure.figure(side)
            let body = figure.silhouette.boundingRect
            for r in figure.regions {
                #expect(body.contains(r.bounds), "\(side):\(r.id) leaves the body outline")
                #expect(r.bounds.minX < mid && r.bounds.maxX > mid, "\(side):\(r.id) is one-sided")
                #expect(r.label.x <= mid + 1, "\(side):\(r.id) label should sit on the viewer's left")
            }
        }
    }

    /// The bundled reference (data/curated/muscles.json via `pnpm seed:build`) only names drawn regions.
    @Test func bundledReferenceMapsEveryMuscleToDrawnRegions() throws {
        let url = try #require(Bundle.main.url(forResource: "reference", withExtension: "json"))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rows = try #require(json["muscles"] as? [[String: Any]])
        let mappings = rows.map {
            MuscleMapping(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "",
                          regionIds: $0["musclemap_ids"] as? [String] ?? [])
        }
        #expect(mappings.map(\.id) == Self.canonical)
        for m in mappings {
            #expect(!m.regionIds.isEmpty)
            for id in m.regionIds { #expect(BodyMapIndex.parse(id) != nil, "\(m.id): \(id)") }
        }
        let index = BodyMapIndex(muscles: mappings)
        for side in BodyMapSide.allCases {
            for r in BodyMapFigure.figure(side).regions {
                #expect(index.muscles(inRegion: r.id, side: side) == [r.id], "\(side):\(r.id)")
            }
        }
    }
}

struct BodyMapHitTestTests {
    private func centre(_ id: String, _ figure: BodyMapFigure) throws -> CGPoint {
        let r = try #require(figure.region(id))
        return r.label
    }

    @Test func pointsInsideAMuscleSelectIt() throws {
        let front = BodyMapFigure.front
        for id in ["chest", "abs", "quads", "biceps", "front_delts", "side_delts", "serratus", "hip_flexors", "abductors"] {
            #expect(front.hitTest(try centre(id, front), tolerance: 0) == id)
        }
        let back = BodyMapFigure.back
        for id in ["lats", "upper_back", "rear_delts", "glutes", "abductors", "hamstrings", "lower_back"] {
            #expect(back.hitTest(try centre(id, back), tolerance: 0) == id)
        }
    }

    @Test func nearMissesSnapToTheClosestMuscleWithinTolerance() throws {
        let back = BodyMapFigure.back
        let rear = try #require(back.region("rear_delts"))
        // Just above the top edge of the rear delt, outside every region.
        let above = CGPoint(x: rear.label.x, y: rear.bounds.minY - 6)
        #expect(back.hitTest(above, tolerance: 0) == nil)
        #expect(back.hitTest(above, tolerance: 12) == "rear_delts" || back.hitTest(above, tolerance: 12) == "side_delts")
    }

    @Test func emptySpaceSelectsNothing() {
        #expect(BodyMapFigure.front.hitTest(CGPoint(x: 5, y: 5), tolerance: 20) == nil)
        #expect(BodyMapFigure.back.hitTest(CGPoint(x: BodyMapArt.artworkSize.width - 5, y: 600), tolerance: 20) == nil)
    }
}

struct BodyMapLayoutTests {
    @Test func fitsBothFiguresSideBySideAndLocatesTaps() throws {
        let layout = BodyMapLayout(size: CGSize(width: 400, height: 400), sides: [.front, .back])
        // Two artwork-wide figures plus a gap, scaled to fit the height or width, centred.
        #expect(layout.scale > 0)
        #expect(layout.contentSize.width <= 400.5 && layout.contentSize.height <= 400.5)
        let front = try #require(BodyMapFigure.front.region("chest"))
        let screen = layout.toView(front.label, side: .front)
        let hit = try #require(layout.locate(screen))
        #expect(hit.side == .front)
        #expect(distance(hit.point, front.label) < 0.01)
        let backPoint = layout.toView(CGPoint(x: 300, y: 500), side: .back)
        #expect(backPoint.x > screen.x)
        #expect(layout.locate(backPoint)?.side == .back)
    }

    @Test func zoomAndPanAreInvertedForTaps() throws {
        var layout = BodyMapLayout(size: CGSize(width: 390, height: 420), sides: [.front, .back])
        layout.zoom = 3
        layout.pan = CGSize(width: 120, height: -80)
        let p = CGPoint(x: 200, y: 700)
        let screen = layout.toView(p, side: .back)
        let hit = try #require(layout.locate(screen))
        #expect(hit.side == .back)
        #expect(distance(hit.point, p) < 0.01)
    }

    @Test func panIsClampedSoTheBodyStaysOnScreen() {
        var layout = BodyMapLayout(size: CGSize(width: 390, height: 420), sides: [.front, .back])
        #expect(layout.clampedPan(CGSize(width: 500, height: 500)) == .zero) // nothing to pan at 1×
        layout.zoom = 2
        let clamped = layout.clampedPan(CGSize(width: 10_000, height: -10_000))
        #expect(clamped.width == 390 / 2 && clamped.height == -420 / 2)
    }

    @Test func pinchZoomKeepsThePointUnderTheFingers() throws {
        let layout = BodyMapLayout(size: CGSize(width: 390, height: 420), sides: [.front, .back])
        let focus = CGPoint(x: 230, y: 200)
        let before = try #require(layout.locate(focus))
        let zoomed = layout.zooming(by: 2.5, around: focus)
        #expect(zoomed.zoom == 2.5)
        let after = try #require(zoomed.locate(focus))
        #expect(after.side == before.side)
        #expect(distance(after.point, before.point) < 0.01)
        #expect(layout.zooming(by: 100, around: focus).zoom == BodyMapLayout.zoomRange.upperBound)
        #expect(zoomed.zooming(by: 0.01, around: focus).zoom == 1)
        #expect(zoomed.zooming(by: 0.01, around: focus).pan == .zero)
    }

    @Test func singleSideUsesTheWholeWidth() {
        let one = BodyMapLayout(size: CGSize(width: 200, height: 1000), sides: [.back])
        #expect(abs(one.contentSize.width - 200) < 0.5)
        #expect(one.locate(CGPoint(x: 100, y: 500))?.side == .back)
    }
}

struct BodyMapIndexTests {
    static let mappings = [
        MuscleMapping(id: "chest", name: "Chest", regionIds: ["front:chest"]),
        MuscleMapping(id: "lats", name: "Lats", regionIds: ["back:lats"]),
        MuscleMapping(id: "side_delts", name: "Side delts", regionIds: ["front:side_delts", "back:side_delts"]),
        MuscleMapping(id: "calves", name: "Calves", regionIds: ["front:calves", "back:calves"]),
        MuscleMapping(id: "bogus", name: "Bogus", regionIds: ["front:wings", "side:chest", "chest"]),
    ]

    @Test func parse() {
        #expect(BodyMapIndex.parse("front:chest")! == (.front, "chest"))
        #expect(BodyMapIndex.parse("back:rear_delts")! == (.back, "rear_delts"))
        #expect(BodyMapIndex.parse("back:chest") == nil)       // not drawn on the back
        #expect(BodyMapIndex.parse("back:upper-back") == nil)  // MuscleMap-era id
        #expect(BodyMapIndex.parse("front:wings") == nil)
        #expect(BodyMapIndex.parse("side:chest") == nil)
        #expect(BodyMapIndex.parse("chest") == nil)
    }

    @Test func fillsPaintEachRegionWithItsMuscle() {
        let index = BodyMapIndex(muscles: Self.mappings)
        #expect(index.fills(side: .back, recovery: ["lats": 55, "side_delts": 91, "chest": 40]) ==
            ["lats": 55, "side_delts": 91])
        #expect(index.fills(side: .front, recovery: ["lats": 55, "side_delts": 91, "chest": 40]) ==
            ["chest": 40, "side_delts": 91])
        #expect(index.fills(side: .front, recovery: [:]).isEmpty)
    }

    @Test func tappedRegionsResolveToMuscles() {
        let index = BodyMapIndex(muscles: Self.mappings)
        #expect(index.muscles(inRegion: "side_delts", side: .back) == ["side_delts"])
        #expect(index.muscles(inRegion: "lats", side: .back) == ["lats"])
        #expect(index.muscles(inRegion: "lats", side: .front) == [])
        #expect(index.muscles(inRegion: "tibialis", side: .front) == [])
    }

    @Test func selectionHighlightsEveryRegionOfTheMuscle() {
        let index = BodyMapIndex(muscles: Self.mappings)
        #expect(index.regions(of: ["calves"], side: .front) == ["calves"])
        #expect(index.regions(of: ["calves", "lats"], side: .back) == ["calves", "lats"])
        #expect(index.regions(of: [], side: .back).isEmpty)
    }

    /// A device still holding MuscleMap-era ids (before the reference sync) falls back to the
    /// region named after the muscle, so the map never goes blank.
    @Test func legacyIdsFallBackToTheMusclesOwnRegion() {
        let index = BodyMapIndex(muscles: [
            MuscleMapping(id: "lats", name: "Lats", regionIds: ["back:upper-back"]),
            MuscleMapping(id: "triceps", name: "Triceps", regionIds: ["front:triceps", "back:triceps"]),
        ])
        #expect(index.muscles(inRegion: "lats", side: .back) == ["lats"])
        #expect(index.muscles(inRegion: "upper_back", side: .back) == [])
        #expect(index.fills(side: .front, recovery: ["lats": 50, "triceps": 70]) == ["triceps": 70])
    }
}

struct RecoveryDetailTextTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func readyIn() {
        #expect(RecoverySummary.readyInText(nil, now: now) == "Ready")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(-60), now: now) == "Ready")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(20 * 60), now: now) == "Ready in 20 min")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(30), now: now) == "Ready in 1 min")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(5.6 * 3_600), now: now) == "Ready in 6 h")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(47 * 3_600), now: now) == "Ready in 47 h")
        #expect(RecoverySummary.readyInText(now.addingTimeInterval(80 * 3_600), now: now) == "Ready in 3 d")
    }

    @Test func weeklySets() {
        let m = TrainingState.MuscleState(id: "chest", recoveryPct: 82, readyAt: nil, weeklyHardSets: 7,
                                          targetMin: 10, targetMax: 20)
        #expect(RecoverySummary.weeklySetsText(m) == "7 / 10–20 sets")
        var half = m
        half.weeklyHardSets = 4.5
        #expect(RecoverySummary.weeklySetsText(half) == "4.5 / 10–20 sets")
    }

    @Test func weeklyVolumeBar() {
        let below = WeeklyVolume(sets: 7, min: 10, max: 20)
        #expect(below.status == .below)
        #expect(below.scaleMax == 25)
        #expect(below.fill == 7.0 / 25)
        #expect(below.bandStart == 10.0 / 25 && below.bandEnd == 20.0 / 25)
        #expect(WeeklyVolume(sets: 12, min: 10, max: 20).status == .inRange)
        #expect(WeeklyVolume(sets: 20, min: 10, max: 20).status == .inRange)
        let over = WeeklyVolume(sets: 30, min: 10, max: 20)
        #expect(over.status == .above)
        #expect(over.fill == 1)
        #expect(over.scaleMax == 30)
        let empty = WeeklyVolume(sets: 0, min: 0, max: 0)
        #expect(empty.scaleMax == 1 && empty.fill == 0)
    }
}
