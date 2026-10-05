import SwiftUI

enum BodyMapSide: String, CaseIterable, Sendable, Identifiable {
    case front, back
    var id: String { rawValue }
    var title: String { self == .front ? "Front" : "Back" }
}

/// One canonical muscle and its body-map region ids ("<front|back>:<region>", muscles.musclemap_ids).
struct MuscleMapping: Equatable, Sendable {
    var id: String
    var name: String
    var regionIds: [String]
}

struct BodyMapOptions: Equatable, Sendable {
    /// Views drawn side by side, left to right.
    var sides: [BodyMapSide] = BodyMapSide.allCases
    /// Tap to select, pinch to zoom, drag to pan when zoomed, double-tap to reset.
    var interactive = true
    /// Muscle names appear once the map is zoomed in.
    var showsLabels = true
}

/// Spec §10: the heatmap is behind a protocol so another renderer (e.g. 3D) can replace it.
/// `recovery` maps canonical muscle id → recovery %, `selected` lists the highlighted muscles and
/// `onSelect` receives the canonical muscle ids under a tapped region.
protocol BodyMapView: View {
    init(muscles: [MuscleMapping], recovery: [String: Double], selected: [String], options: BodyMapOptions,
         onSelect: @escaping ([String]) -> Void)
}

typealias DefaultBodyMap = AnatomyBodyMap
