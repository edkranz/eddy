import SwiftUI

/// One view of the body with its paths parsed, plus hit-testing. Coordinates are artwork units.
struct BodyMapFigure: Sendable {
    struct Region: Sendable, Identifiable {
        let id: String
        let path: Path
        let bounds: CGRect
        let label: CGPoint
    }

    let side: BodyMapSide
    let silhouette: Path
    let inactive: Path
    let details: Path
    let regions: [Region]

    init(side: BodyMapSide) {
        let art = BodyMapArt.art(for: side)
        self.side = side
        silhouette = BodyMapPathParser.parse(art.silhouette) ?? Path()
        inactive = art.inactive.isEmpty ? Path() : BodyMapPathParser.parse(art.inactive) ?? Path()
        details = BodyMapPathParser.parse(art.details) ?? Path()
        regions = art.regions.map { r in
            let path = BodyMapPathParser.parse(r.path) ?? Path()
            return Region(id: r.id, path: path, bounds: path.boundingRect, label: r.label)
        }
    }

    static let front = BodyMapFigure(side: .front)
    static let back = BodyMapFigure(side: .back)

    static func figure(_ side: BodyMapSide) -> BodyMapFigure {
        side == .front ? front : back
    }

    func region(_ id: String) -> Region? {
        regions.first { $0.id == id }
    }

    /// The region under `point`. A point inside a muscle picks it (the smallest one if shapes
    /// overlap). Otherwise the muscle whose outline is closest, if it is within `tolerance` —
    /// this gives small muscles (serratus, hip flexors) a generous touch target.
    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> String? {
        func smallest(_ candidates: [Region]) -> String? {
            candidates.min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }?.id
        }
        if let id = smallest(regions.filter { $0.bounds.contains(point) && $0.path.contains(point) }) {
            return id
        }
        guard tolerance > 0 else { return nil }
        // Grow the search radius in steps so the nearest outline wins over a larger one further away.
        for step in 1...4 {
            let radius = tolerance * CGFloat(step) / 4
            let near = regions.filter {
                $0.bounds.insetBy(dx: -radius, dy: -radius).contains(point)
                    && $0.path.strokedPath(StrokeStyle(lineWidth: radius * 2, lineJoin: .round)).contains(point)
            }
            if let id = smallest(near) { return id }
        }
        return nil
    }
}
