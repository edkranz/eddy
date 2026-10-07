import SwiftUI
import UIKit

/// The body map's UIKit renderer: the figures are vector shape layers (built once from the generated
/// artwork) in a content view that a UIScrollView zooms (1–4×) and pans. Zooming and panning are the
/// scroll view's own gestures, so they track the fingers with no per-frame work on the main thread;
/// muscle names are placed once each zoom or pan settles. Panning is only enabled while zoomed in, so
/// at 1× a vertical swipe scrolls the page around the map.
final class BodyMapScrollView: UIScrollView, UIScrollViewDelegate {
    /// Touch slop around each muscle, in screen points.
    static let touchTolerance: CGFloat = 18
    /// Muscle names appear from this zoom.
    static let labelZoom: CGFloat = 1.6
    /// Double-tapping at 1× zooms to this scale around the tap.
    static let doubleTapZoom: CGFloat = 2.5

    var onSelect: ([String]) -> Void = { _ in }
    /// Called with the zoom scale once a zoom settles.
    var onZoom: (CGFloat) -> Void = { _ in }

    private(set) var index = BodyMapIndex(muscles: [])
    private var names: [String: String] = [:]
    private var recovery: [String: Double] = [:]
    private var selected: [String] = []
    private(set) var options = BodyMapOptions()
    /// Grey Ledger tokens: strokes, silhouette and the recovery ramp's stops (spec §8).
    private(set) var palette: EddyPalette = .light

    /// The zoomed view: shape layers for each figure plus the label views, in content coordinates.
    let contentView = UIView()
    private var figures: [BodyMapSide: FigureLayers] = [:]
    private var labelViews: [String: BodyMapLabelView] = [:]
    private var laidOutSize: CGSize = .zero
    private let singleTap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()

    /// The layers of one figure. Paths are assigned once; updates only change colours and line widths.
    private final class FigureLayers {
        let container = CALayer()
        let silhouette = CAShapeLayer()
        let inactive = CAShapeLayer()
        let details = CAShapeLayer()
        let regions: [(id: String, layer: CAShapeLayer)]
        let selection = CAShapeLayer()

        init(_ figure: BodyMapFigure) {
            container.anchorPoint = .zero
            silhouette.path = figure.silhouette.cgPath
            inactive.path = figure.inactive.cgPath
            details.path = figure.details.cgPath
            details.fillColor = nil
            regions = figure.regions.map { region in
                let layer = CAShapeLayer()
                layer.path = region.path.cgPath
                return (region.id, layer)
            }
            selection.fillColor = nil
            selection.lineJoin = .round
            for layer in [silhouette, inactive, details] + regions.map(\.layer) + [selection] {
                container.addSublayer(layer)
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = BodyMapLayout.zoomRange.lowerBound
        maximumZoomScale = BodyMapLayout.zoomRange.upperBound
        bouncesZoom = true
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        panGestureRecognizer.isEnabled = false
        addSubview(contentView)

        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(handleDoubleTap(_:)))
        singleTap.addTarget(self, action: #selector(handleTap(_:)))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(singleTap)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: BodyMapScrollView, _) in
            view.applyColors()
            view.applyLabelColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Inputs

    func update(index: BodyMapIndex, names: [String: String], recovery: [String: Double], selected: [String],
                options: BodyMapOptions, palette: EddyPalette = .light) {
        let relayout = options != self.options || figures.isEmpty
        let repaint = palette != self.palette
        let recolour = relayout || repaint || index != self.index || recovery != self.recovery || selected != self.selected
        self.palette = palette
        let relabel = recolour || names != self.names
        self.index = index
        self.names = names
        self.recovery = recovery
        self.selected = selected
        self.options = options
        isUserInteractionEnabled = options.interactive
        pinchGestureRecognizer?.isEnabled = options.interactive
        if relayout {
            buildFigures()
            laidOutSize = .zero
            setNeedsLayout()
        }
        if recolour { applyColors() }
        if repaint { applyLabelColors() }
        if relabel { updateLabels(animated: false) }
    }

    private func buildFigures() {
        figures.values.forEach { $0.container.removeFromSuperlayer() }
        figures = [:]
        for side in options.sides {
            let layers = FigureLayers(BodyMapFigure.figure(side))
            contentView.layer.insertSublayer(layers.container, at: UInt32(figures.count))
            figures[side] = layers
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize, bounds.width > 0, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        setZoomScale(minimumZoomScale, animated: false)
        contentView.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
        let layout = contentLayout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (side, layers) in figures {
            layers.container.frame = contentView.bounds
            layers.container.sublayerTransform = CATransform3DMakeAffineTransform(layout.transform(for: side))
        }
        CATransaction.commit()
        applyLineWidths()
        updateLabels(animated: false)
    }

    /// Figure placement in the content view (its size at 1×).
    var contentLayout: BodyMapLayout {
        BodyMapLayout(size: contentView.bounds.size, sides: options.sides)
    }

    /// Screen points per artwork unit at the current zoom.
    private var pointsPerUnit: CGFloat { max(contentLayout.scale * zoomScale, 0.0001) }

    // MARK: - Drawing

    /// The map's layers in a theme's tokens (spec §8): silhouette `cell`, outline `ink`, details `ink2`, inactive parts
    /// `hairline`, seams `paper`, selection `ink`, and `muted` for a muscle with no data yet.
    struct Palette {
        let body: CGColor
        let outline: CGColor
        let details: CGColor
        let inactive: CGColor
        let noData: EddyRGB
        let seam: CGColor
        let selection: CGColor
        let stops: RecoveryStops

        init(palette: EddyPalette) {
            body = palette.tokens.cell.cgColor()
            outline = palette.tokens.ink.cgColor()
            details = palette.resolved(.ink2).cgColor()
            inactive = palette.resolved(.hairline).cgColor()
            noData = palette.tokens.muted
            seam = palette.tokens.paper.cgColor()
            selection = palette.tokens.ink.cgColor()
            stops = palette.recovery
        }
    }

    /// Fills each muscle with its recovery colour (`muted` until training state arrives) and outlines the selection.
    /// Only colours change: the paths were set when the layers were built.
    func applyColors() {
        let colors = Palette(palette: palette)
        let hasSelection = !selected.isEmpty
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (side, layers) in figures {
            let fills = index.fills(side: side, recovery: recovery)
            let highlighted = index.regions(of: selected, side: side)
            layers.silhouette.fillColor = colors.body
            layers.silhouette.strokeColor = colors.outline
            layers.inactive.fillColor = colors.inactive
            layers.details.strokeColor = colors.details
            let selection = CGMutablePath()
            let figure = BodyMapFigure.figure(side)
            for (i, (id, layer)) in layers.regions.enumerated() {
                let dimmed = hasSelection && !highlighted.contains(id)
                let alpha = dimmed ? 0.45 : 1
                layer.fillColor = fills[id].map { RecoveryColor.cgColor(for: $0, alpha: alpha, stops: colors.stops) }
                    ?? colors.noData.cgColor(alpha: alpha)
                layer.strokeColor = colors.seam
                if highlighted.contains(id) { selection.addPath(figure.regions[i].path.cgPath) }
            }
            layers.selection.path = selection
            layers.selection.strokeColor = colors.selection
        }
        CATransaction.commit()
    }

    /// Muscle names: ink on paper.
    private func applyLabelColors() {
        for label in labelViews.values { label.apply(palette) }
    }

    /// Outlines keep a constant on-screen width: set once per layout and once per settled zoom.
    private func applyLineWidths() {
        let unit = 1 / pointsPerUnit
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layers in figures.values {
            layers.silhouette.lineWidth = EddyStroke.BodyMap.outline * unit
            layers.details.lineWidth = EddyStroke.BodyMap.details * unit
            for (_, layer) in layers.regions { layer.lineWidth = EddyStroke.BodyMap.seam * unit }
            layers.selection.lineWidth = EddyStroke.BodyMap.selection * unit
        }
        CATransaction.commit()
    }

    // MARK: - Labels

    /// Places muscle names for the current zoom and visible area: one pass when a zoom or pan settles,
    /// never per frame. Labels live in content coordinates (so they pan with the body for free) and are
    /// counter-scaled to stay 11 pt. A name that would overlap one already placed is skipped.
    func updateLabels(animated: Bool) {
        let show = options.showsLabels && options.interactive && zoomScale >= Self.labelZoom - 0.001
            && contentView.bounds.width > 0
        guard show else {
            setLabels(visible: [:], animated: animated)
            return
        }
        let zoom = zoomScale
        let layout = contentLayout
        let viewport = convert(bounds, to: contentView)
        let anchorArea = viewport.insetBy(dx: 30 / zoom, dy: 12 / zoom)
        var placed: [CGRect] = []
        var visible: [String: CGPoint] = [:]
        for side in options.sides {
            for region in BodyMapFigure.figure(side).regions {
                guard let name = index.muscles(inRegion: region.id, side: side).first.flatMap({ names[$0] })
                else { continue }
                // The figure is symmetric: use the mirrored anchor when the left one is off screen.
                let mirrored = CGPoint(x: BodyMapArt.artworkSize.width - region.label.x, y: region.label.y)
                guard let point = [region.label, mirrored].map({ layout.toView($0, side: side) })
                    .first(where: anchorArea.contains) else { continue }
                let key = "\(side.rawValue):\(region.id)"
                let label = labelView(key, text: name)
                let size = label.bounds.size
                let rect = CGRect(x: point.x - size.width / zoom / 2, y: point.y - size.height / zoom / 2,
                                  width: size.width / zoom, height: size.height / zoom)
                let gap = 2 / zoom
                guard viewport.contains(rect),
                      !placed.contains(where: { $0.insetBy(dx: -gap, dy: -gap).intersects(rect) }) else { continue }
                placed.append(rect)
                visible[key] = point
            }
        }
        setLabels(visible: visible, animated: animated)
    }

    private func labelView(_ key: String, text: String) -> BodyMapLabelView {
        if let label = labelViews[key] {
            label.setText(text)
            return label
        }
        let label = BodyMapLabelView()
        label.apply(palette)
        label.setText(text)
        label.alpha = 0
        contentView.addSubview(label)
        labelViews[key] = label
        return label
    }

    private func setLabels(visible: [String: CGPoint], animated: Bool) {
        let scale = CGAffineTransform(scaleX: 1 / zoomScale, y: 1 / zoomScale)
        for (key, label) in labelViews {
            if let point = visible[key] {
                if label.alpha == 0 {
                    label.center = point
                    label.transform = scale
                }
                let show = {
                    label.center = point
                    label.transform = scale
                    label.alpha = 1
                }
                if animated {
                    UIView.animate(withDuration: 0.18, delay: 0, options: .beginFromCurrentState, animations: show)
                } else {
                    show()
                }
            } else if label.alpha != 0 {
                if animated {
                    UIView.animate(withDuration: 0.12, delay: 0, options: .beginFromCurrentState) { label.alpha = 0 }
                } else {
                    label.alpha = 0
                }
            }
        }
    }

    /// A region's current fill (for tests).
    func fillColor(ofRegion id: String, side: BodyMapSide) -> CGColor? {
        figures[side]?.regions.first { $0.id == id }?.layer.fillColor
    }

    /// Names currently shown (for tests).
    var visibleLabelTexts: [String] {
        labelViews.values.filter { $0.alpha > 0 }.compactMap(\.text).sorted()
    }

    // MARK: - Taps

    /// Canonical muscles under a point in this scroll view's coordinates (bounds, i.e. after zoom and pan).
    func muscles(at point: CGPoint) -> [String] {
        let content = convert(point, to: contentView)
        guard let (side, artPoint) = contentLayout.locate(content) else { return [] }
        let tolerance = Self.touchTolerance / pointsPerUnit
        guard let region = BodyMapFigure.figure(side).hitTest(artPoint, tolerance: tolerance) else { return [] }
        return index.muscles(inRegion: region, side: side)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let ids = muscles(at: gesture.location(in: self))
        if !ids.isEmpty { onSelect(ids) }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale + 0.01 {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = gesture.location(in: contentView)
            let size = CGSize(width: bounds.width / Self.doubleTapZoom, height: bounds.height / Self.doubleTapZoom)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height), animated: true)
        }
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        setLabels(visible: [:], animated: true)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let zoomed = zoomScale > minimumZoomScale + 0.001
        if panGestureRecognizer.isEnabled != zoomed { panGestureRecognizer.isEnabled = zoomed }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        applyLineWidths()
        updateLabels(animated: true)
        onZoom(scale)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { updateLabels(animated: true) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateLabels(animated: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        updateLabels(animated: true)
    }
}

/// A muscle name on a paper tag (no radius). Sized once per text; positioned by the map.
final class BodyMapLabelView: UILabel {
    private static let padding = CGSize(width: 6, height: 3)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = UIFont(name: EddyWeight.semibold.postScriptName, size: 11) ?? .systemFont(ofSize: 11, weight: .semibold)
        textAlignment = .center
        apply(.light)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(_ palette: EddyPalette) {
        textColor = palette.tokens.ink.uiColor
        backgroundColor = palette.tokens.paper.uiColor.withAlphaComponent(0.88)
    }

    func setText(_ value: String) {
        guard value != text else { return }
        text = value
        let fit = sizeThatFits(CGSize(width: 200, height: 40))
        bounds.size = CGSize(width: ceil(fit.width) + 2 * Self.padding.width,
                             height: ceil(fit.height) + 2 * Self.padding.height)
    }
}
