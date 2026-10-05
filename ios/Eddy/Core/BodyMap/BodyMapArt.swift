import CoreGraphics

/// Raw vector artwork for one view of the body (path data in artwork units, see BodyMapArtwork.swift).
struct BodyMapArt: Sendable {
    struct Region: Sendable {
        /// The canonical muscle the region shows (region ids in muscles.musclemap_ids).
        let id: String
        /// Where the muscle's name goes when labels are on: the centre of its largest piece on the viewer's left.
        let label: CGPoint
        let path: String
    }

    /// The body outline, filled with the neutral body colour.
    let silhouette: String
    /// Non-interactive anatomy drawn in a neutral tone (knees, shins). May be empty.
    let inactive: String
    /// Head, hands and feet: only their outline is drawn.
    let details: String
    let regions: [Region]

    static func art(for side: BodyMapSide) -> BodyMapArt {
        side == .front ? front : back
    }

    static let frontRegionIds = Set(front.regions.map(\.id))
    static let backRegionIds = Set(back.regions.map(\.id))

    static func regionIds(for side: BodyMapSide) -> Set<String> {
        side == .front ? frontRegionIds : backRegionIds
    }
}
