import SwiftUI

/// Eddy's body map: front and back figures side by side, each muscle filled with the theme's recovery ramp.
/// Tap a muscle to select it, pinch to zoom (names appear), drag to pan while zoomed, double-tap to zoom
/// in or reset. Rendering, zoom and pan are UIKit (BodyMapScrollView) so they feel native; until training
/// state arrives every muscle is drawn in `muted`, so the map never waits on the network.
struct AnatomyBodyMap: BodyMapView {
    let index: BodyMapIndex
    let names: [String: String]
    let recovery: [String: Double]
    let selected: [String]
    let options: BodyMapOptions
    let onSelect: ([String]) -> Void
    /// The settled zoom, for VoiceOver (updated when a pinch or double-tap ends, not per frame).
    @State private var zoom: CGFloat = 1
    @Environment(\.eddyPalette) private var palette

    init(muscles: [MuscleMapping], recovery: [String: Double], selected: [String] = [],
         options: BodyMapOptions = BodyMapOptions(), onSelect: @escaping ([String]) -> Void = { _ in }) {
        index = BodyMapIndex(muscles: muscles)
        names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        self.recovery = recovery
        self.selected = selected
        self.options = options
        self.onSelect = onSelect
    }

    var body: some View {
        Representable(map: self, palette: palette) { zoom = $0 }
            .aspectRatio(BodyMapLayout.aspectRatio(sides: options.sides.count), contentMode: .fit)
            .sensoryFeedback(.selection, trigger: selected)
            .accessibilityElement()
            .accessibilityLabel("Muscle recovery map, \(options.sides.map(\.title).joined(separator: " and ").lowercased())")
            .accessibilityValue(options.interactive ? "Zoom \(Int((zoom * 100).rounded()))%" : "")
            .accessibilityHint(options.interactive ? "Pinch to zoom. Every muscle is also listed below." : "")
    }

    private struct Representable: UIViewRepresentable {
        let map: AnatomyBodyMap
        let palette: EddyPalette
        let onZoom: (CGFloat) -> Void

        func makeUIView(context: Context) -> BodyMapScrollView {
            BodyMapScrollView(frame: .zero)
        }

        func updateUIView(_ view: BodyMapScrollView, context: Context) {
            view.onSelect = map.onSelect
            view.onZoom = onZoom
            view.update(index: map.index, names: map.names, recovery: map.recovery, selected: map.selected,
                        options: map.options, palette: palette)
        }
    }
}
