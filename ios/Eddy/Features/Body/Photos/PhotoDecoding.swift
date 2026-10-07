import ImageIO
import UIKit

/// Progress photos are 2048 px JPEGs; a grid cell shows a fraction of that. Decoding goes through ImageIO, downsampled
/// to what is shown, off the main actor, and grid thumbnails are kept in a bounded memory cache.
enum PhotoDecoding {
    /// A grid cell is ~120 × 160 pt; ~3× its pixels on a 3× screen.
    static let thumbnailPixels: CGFloat = 600
    /// Compare and full-screen views: the long edge of a phone screen in pixels is under this.
    static let screenPixels: CGFloat = 2048

    /// A decoded (not lazily decoded) image whose long edge is at most `maxPixels`, orientation applied. Pure: run it
    /// off the main actor.
    nonisolated static func image(_ data: Data, maxPixels: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Decodes `data` in a detached task.
    static func decode(_ data: Data, maxPixels: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { image(data, maxPixels: maxPixels) }.value
    }

    /// Grid thumbnails by photo id (a photo's bytes never change under its id). Bounded; NSCache also empties itself
    /// under memory pressure.
    static let thumbnails = ThumbnailCache()

    final class ThumbnailCache: @unchecked Sendable {   // NSCache is thread-safe
        private let cache: NSCache<NSUUID, UIImage> = {
            let cache = NSCache<NSUUID, UIImage>()
            cache.countLimit = 120
            cache.totalCostLimit = 64 * 1024 * 1024
            return cache
        }()

        func image(for id: UUID) -> UIImage? { cache.object(forKey: id as NSUUID) }

        func store(_ image: UIImage, for id: UUID) {
            let pixels = (image.cgImage.map { $0.bytesPerRow * $0.height }) ?? 0
            cache.setObject(image, forKey: id as NSUUID, cost: pixels)
        }

        func removeAll() { cache.removeAllObjects() }
    }
}
