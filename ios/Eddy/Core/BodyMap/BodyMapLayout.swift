import CoreGraphics

/// Where the figures sit in the view: fitted side by side, then zoomed about the view centre and panned.
/// Converts artwork points to view points (drawing) and back (tapping).
struct BodyMapLayout: Equatable, Sendable {
    static let gap: CGFloat = 36          // artwork units between the front and back figures
    static let zoomRange: ClosedRange<CGFloat> = 1...4

    var size: CGSize
    var sides: [BodyMapSide]
    var zoom: CGFloat = 1
    var pan: CGSize = .zero

    static var artwork: CGSize { BodyMapArt.artworkSize }

    /// Width / height of the artwork for `count` figures (for `.aspectRatio`).
    static func aspectRatio(sides count: Int) -> CGFloat {
        let n = CGFloat(max(count, 1))
        return (n * artwork.width + (n - 1) * gap) / artwork.height
    }

    private var artworkWidth: CGFloat {
        let n = CGFloat(max(sides.count, 1))
        return n * Self.artwork.width + (n - 1) * Self.gap
    }

    /// Artwork → view scale at 1× zoom.
    var scale: CGFloat {
        guard size.width > 0, size.height > 0 else { return 0 }
        return min(size.width / artworkWidth, size.height / Self.artwork.height)
    }

    var contentSize: CGSize { CGSize(width: artworkWidth * scale, height: Self.artwork.height * scale) }

    private var origin: CGPoint {
        CGPoint(x: (size.width - contentSize.width) / 2, y: (size.height - contentSize.height) / 2)
    }

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    /// Total artwork → view scale, for line widths that should stay constant on screen.
    var pointsPerUnit: CGFloat { scale * zoom }

    /// Artwork → view transform for one figure.
    func transform(for side: BodyMapSide) -> CGAffineTransform {
        let i = CGFloat(sides.firstIndex(of: side) ?? 0)
        return CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: origin.x + i * (Self.artwork.width + Self.gap) * scale,
                                             y: origin.y))
            .concatenating(CGAffineTransform(translationX: -center.x, y: -center.y))
            .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: center.x + pan.width, y: center.y + pan.height))
    }

    func toView(_ point: CGPoint, side: BodyMapSide) -> CGPoint {
        point.applying(transform(for: side))
    }

    /// The figure and artwork point under a view point (the nearer figure when it falls in the gap).
    func locate(_ viewPoint: CGPoint) -> (side: BodyMapSide, point: CGPoint)? {
        guard scale > 0, !sides.isEmpty else { return nil }
        let base = CGPoint(x: center.x + (viewPoint.x - pan.width - center.x) / zoom,
                           y: center.y + (viewPoint.y - pan.height - center.y) / zoom)
        let x = (base.x - origin.x) / scale
        let y = (base.y - origin.y) / scale
        let stride = Self.artwork.width + Self.gap
        let i = min(max(Int(((x + Self.gap / 2) / stride).rounded(.down)), 0), sides.count - 1)
        return (sides[i], CGPoint(x: x - CGFloat(i) * stride, y: y))
    }

    /// Keeps the zoomed content covering the view: at most half the extra size in each direction.
    func clampedPan(_ proposed: CGSize) -> CGSize {
        let maxX = size.width * (zoom - 1) / 2
        let maxY = size.height * (zoom - 1) / 2
        return CGSize(width: min(max(proposed.width, -maxX), maxX), height: min(max(proposed.height, -maxY), maxY))
    }

    /// Zooms by `factor` keeping `focus` (a view point) fixed, within `zoomRange`.
    func zooming(by factor: CGFloat, around focus: CGPoint) -> BodyMapLayout {
        var next = self
        next.zoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let k = next.zoom / zoom
        let fx = focus.x - center.x, fy = focus.y - center.y
        next.pan = next.clampedPan(CGSize(width: fx * (1 - k) + pan.width * k, height: fy * (1 - k) + pan.height * k))
        return next
    }
}
