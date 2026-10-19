import XCTest

/// Reads a screenshot's pixels in points (spec §8, #20 - Sticky titles): XCUITest frames ignore what covers them, so
/// whether content shows behind the navigation bar is checked on the image itself.
struct BarPixels {
    private let data: [UInt8]
    private let width: Int
    private let height: Int
    private let scale: CGFloat

    init(_ shot: XCUIScreenshot, pointWidth: CGFloat) {
        let image = shot.image.cgImage!
        width = image.width
        height = image.height
        scale = CGFloat(image.width) / pointWidth
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        data = bytes
    }

    /// The colour at a point, each channel 0…1.
    func rgba(at p: CGPoint) -> SIMD4<Double> {
        let x = min(width - 1, max(0, Int(p.x * scale)))
        let y = min(height - 1, max(0, Int(p.y * scale)))
        let i = (y * width + x) * 4
        return SIMD4(Double(data[i]), Double(data[i + 1]), Double(data[i + 2]), Double(data[i + 3])) / 255
    }

    /// Points every `step` across `bar`, leaving out the given rectangles (the bar's keys and title).
    static func samples(in bar: CGRect, excluding: [CGRect], step: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        var y = bar.minY + step / 2
        while y < bar.maxY {
            var x = bar.minX + step / 2
            while x < bar.maxX {
                let p = CGPoint(x: x, y: y)
                if !excluding.contains(where: { $0.contains(p) }) { out.append(p) }
                x += step
            }
            y += step
        }
        return out
    }
}
