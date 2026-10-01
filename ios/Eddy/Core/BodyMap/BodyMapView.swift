import SwiftUI

enum BodyMapSide: String, CaseIterable, Sendable, Identifiable {
    case front, back
    var id: String { rawValue }
    var title: String { self == .front ? "Front" : "Back" }
}

/// One canonical muscle and its body-map region ids (muscles.musclemap_ids).
struct MuscleMapping: Equatable, Sendable {
    var id: String
    var musclemapIds: [String]
}

/// Spec §10: the heatmap is behind a protocol so a 3D implementation can replace MuscleMap later.
/// `recovery` maps canonical muscle id → recovery %. `onSelect` receives the canonical muscle
/// ids under the tapped region (several when muscles share a region, e.g. lats + upper_back).
protocol BodyMapView: View {
    init(side: BodyMapSide, female: Bool, muscles: [MuscleMapping], recovery: [String: Double],
         onSelect: @escaping ([String]) -> Void)
}

typealias DefaultBodyMap = MuscleMapBodyView
