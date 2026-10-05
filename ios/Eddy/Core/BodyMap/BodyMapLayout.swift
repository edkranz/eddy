import CoreGraphics

/// Where the figures sit in the map's content view (its size at 1× zoom): fitted side by side and centred.
/// Converts artwork points to content points (drawing) and back (tapping). Zoom and pan belong to the
/// scroll view around the content (BodyMapScrollView), so a tap is first converted into content coordinates.
struct BodyMapLayout: Equatable, Sendable {
    static let gap: CGFloat = 36          // artwork units between the front and back figures
    static let zoomRange: ClosedRange<CGFloat> = 1...4

    var size: CGSize
    var sides: [BodyMapSide]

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

    /// Artwork → content scale.
    var scale: CGFloat {
        guard size.width > 0, size.height > 0 else { return 0 }
        return min(size.width / artworkWidth, size.height / Self.artwork.height)
    }

    var contentSize: CGSize { CGSize(width: artworkWidth * scale, height: Self.artwork.height * scale) }

    private var origin: CGPoint {
        CGPoint(x: (size.width - contentSize.width) / 2, y: (size.height - contentSize.height) / 2)
    }

    /// Artwork → content transform for one figure.
    func transform(for side: BodyMapSide) -> CGAffineTransform {
        let i = CGFloat(sides.firstIndex(of: side) ?? 0)
        return CGAffineTransform(translationX: origin.x + i * (Self.artwork.width + Self.gap) * scale, y: origin.y)
            .scaledBy(x: scale, y: scale)
    }

    func toView(_ point: CGPoint, side: BodyMapSide) -> CGPoint {
        point.applying(transform(for: side))
    }

    /// The figure and artwork point under a content point (the nearer figure when it falls in the gap).
    func locate(_ viewPoint: CGPoint) -> (side: BodyMapSide, point: CGPoint)? {
        guard scale > 0, !sides.isEmpty else { return nil }
        let x = (viewPoint.x - origin.x) / scale
        let y = (viewPoint.y - origin.y) / scale
        let stride = Self.artwork.width + Self.gap
        let i = min(max(Int(((x + Self.gap / 2) / stride).rounded(.down)), 0), sides.count - 1)
        return (sides[i], CGPoint(x: x - CGFloat(i) * stride, y: y))
    }
}
