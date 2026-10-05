import SwiftUI

/// Vector artwork for one view of the body, in artwork units (see BodyMapArtwork.swift). The generated
/// `front` / `back` statics build their paths with direct path calls once, on first use; nothing is parsed.
struct BodyMapArt: Sendable {
    struct Region: Sendable {
        /// The canonical muscle the region shows (region ids in muscles.musclemap_ids).
        let id: String
        /// Where the muscle's name goes when labels are on: the centre of its largest piece on the viewer's left.
        let label: CGPoint
        let path: Path
    }

    /// The body outline, filled with the neutral body colour.
    let silhouette: Path
    /// Non-interactive anatomy drawn in a neutral tone (knees, shins). May be empty.
    let inactive: Path
    /// Head, hands and feet: only their outline is drawn.
    let details: Path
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
