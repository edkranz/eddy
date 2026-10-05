import SwiftUI

/// Eddy's body map: front and back figures side by side, each muscle filled with its recovery colour.
/// Tap a muscle to select it, pinch to zoom (names appear), drag to pan while zoomed, double-tap to reset.
struct AnatomyBodyMap: BodyMapView {
    let index: BodyMapIndex
    let names: [String: String]
    let recovery: [String: Double]
    let selected: [String]
    let options: BodyMapOptions
    let onSelect: ([String]) -> Void

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var pinch: Pinch?
    @GestureState private var drag: CGSize = .zero
    @Environment(\.colorScheme) private var colorScheme

    /// Touch slop around each muscle, in screen points.
    private static let touchTolerance: CGFloat = 18
    private static let labelZoom: CGFloat = 1.6

    private struct Pinch: Equatable {
        var factor: CGFloat
        var focus: CGPoint
    }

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
        GeometryReader { geo in
            let layout = currentLayout(geo.size)
            Canvas { context, _ in draw(in: &context, layout: layout) }
                .contentShape(Rectangle())
                .gesture(tapGestures(layout), including: options.interactive ? .all : .none)
                .simultaneousGesture(magnify(geo.size), including: options.interactive ? .all : .none)
                .highPriorityGesture(panGesture(layout), including: options.interactive && zoom > 1 ? .all : .none)
        }
        .aspectRatio(BodyMapLayout.aspectRatio(sides: options.sides.count), contentMode: .fit)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement()
        .accessibilityLabel("Muscle recovery map, \(options.sides.map(\.title).joined(separator: " and ").lowercased())")
        .accessibilityHint(options.interactive ? "Pinch to zoom. Every muscle is also listed below." : "")
    }

    // MARK: - Layout and gestures

    private func committedLayout(_ size: CGSize) -> BodyMapLayout {
        BodyMapLayout(size: size, sides: options.sides, zoom: zoom, pan: pan)
    }

    /// The committed zoom/pan with any in-flight pinch or drag applied.
    private func currentLayout(_ size: CGSize) -> BodyMapLayout {
        var layout = committedLayout(size)
        if let pinch { layout = layout.zooming(by: pinch.factor, around: pinch.focus) }
        if drag != .zero {
            layout.pan = layout.clampedPan(CGSize(width: layout.pan.width + drag.width,
                                                  height: layout.pan.height + drag.height))
        }
        return layout
    }

    private func tapGestures(_ layout: BodyMapLayout) -> some Gesture {
        TapGesture(count: 2)
            .onEnded {
                withAnimation(.snappy) { zoom = 1; pan = .zero }
            }
            .exclusively(before: SpatialTapGesture().onEnded { value in select(at: value.location, layout: layout) })
    }

    private func magnify(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = Pinch(factor: value.magnification, focus: value.startLocation)
            }
            .onEnded { value in
                let next = committedLayout(size).zooming(by: value.magnification, around: value.startLocation)
                zoom = next.zoom
                pan = next.pan
            }
    }

    private func panGesture(_ layout: BodyMapLayout) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                var committed = layout
                committed.pan = pan
                pan = committed.clampedPan(CGSize(width: pan.width + value.translation.width,
                                                  height: pan.height + value.translation.height))
            }
    }

    private func select(at location: CGPoint, layout: BodyMapLayout) {
        guard let (side, point) = layout.locate(location) else { return }
        let tolerance = Self.touchTolerance / max(layout.pointsPerUnit, 0.0001)
        guard let region = BodyMapFigure.figure(side).hitTest(point, tolerance: tolerance) else { return }
        let ids = index.muscles(inRegion: region, side: side)
        if !ids.isEmpty { onSelect(ids) }
    }

    // MARK: - Drawing

    private struct Palette {
        let body: Color
        let outline: Color
        let inactive: Color
        let noData: Color
        let seam: Color
        let selection: Color
    }

    private var palette: Palette {
        colorScheme == .dark
            ? Palette(body: Color(white: 0.16), outline: Color(white: 0.34), inactive: Color(white: 0.21),
                      noData: Color(white: 0.30), seam: Color.black.opacity(0.35), selection: .white)
            : Palette(body: Color(white: 0.925), outline: Color(white: 0.74), inactive: Color(white: 0.86),
                      noData: Color(white: 0.78), seam: Color.white.opacity(0.55), selection: Color(white: 0.08))
    }

    private func draw(in context: inout GraphicsContext, layout: BodyMapLayout) {
        let colors = palette
        let unit = 1 / max(layout.pointsPerUnit, 0.0001) // one screen point in artwork units
        let hasSelection = !selected.isEmpty
        var labels: [(String, CGPoint)] = []

        for side in options.sides {
            let figure = BodyMapFigure.figure(side)
            let fills = index.fills(side: side, recovery: recovery)
            let highlighted = index.regions(of: selected, side: side)
            var ctx = context
            ctx.concatenate(layout.transform(for: side))

            ctx.fill(figure.silhouette, with: .color(colors.body))
            ctx.stroke(figure.silhouette, with: .color(colors.outline), lineWidth: 1 * unit)
            ctx.fill(figure.inactive, with: .color(colors.inactive))
            ctx.stroke(figure.details, with: .color(colors.outline.opacity(0.7)), lineWidth: 0.6 * unit)

            for region in figure.regions {
                let pct = fills[region.id]
                var color = pct.map(RecoveryColor.color(for:)) ?? colors.noData
                if hasSelection && !highlighted.contains(region.id) { color = color.opacity(0.45) }
                ctx.fill(region.path, with: .color(color))
                ctx.stroke(region.path, with: .color(colors.seam), lineWidth: 0.5 * unit)
                if options.showsLabels && options.interactive && layout.zoom >= Self.labelZoom {
                    let ids = index.muscles(inRegion: region.id, side: side)
                    if let name = ids.first.flatMap({ names[$0] }) {
                        // The figure is symmetric: use the mirrored anchor when the left one is off screen.
                        let mirrored = CGPoint(x: BodyMapArt.artworkSize.width - region.label.x, y: region.label.y)
                        let visible = CGRect(origin: .zero, size: layout.size).insetBy(dx: 30, dy: 12)
                        if let point = [region.label, mirrored].map({ layout.toView($0, side: side) })
                            .first(where: visible.contains) {
                            labels.append((name, point))
                        }
                    }
                }
            }
            for region in figure.regions where highlighted.contains(region.id) {
                ctx.stroke(region.path, with: .color(colors.selection),
                           style: StrokeStyle(lineWidth: 2.5 * unit, lineJoin: .round))
            }
        }

        var placed: [CGRect] = []
        let bounds = CGRect(origin: .zero, size: layout.size)
        for (name, point) in labels { drawLabel(name, at: point, within: bounds, avoiding: &placed, in: &context) }
    }

    /// A name in a small capsule; skipped when it would be cut off or overlap a label already drawn.
    private func drawLabel(_ name: String, at point: CGPoint, within bounds: CGRect, avoiding placed: inout [CGRect],
                           in context: inout GraphicsContext) {
        let text = context.resolve(Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary))
        let size = text.measure(in: CGSize(width: 200, height: 40))
        let rect = CGRect(x: point.x - size.width / 2 - 6, y: point.y - size.height / 2 - 3,
                          width: size.width + 12, height: size.height + 6)
        guard bounds.contains(rect), !placed.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(rect) }) else {
            return
        }
        placed.append(rect)
        let background = colorScheme == .dark ? Color.black.opacity(0.72) : Color.white.opacity(0.88)
        context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(background))
        context.draw(text, at: point, anchor: .center)
    }
}
