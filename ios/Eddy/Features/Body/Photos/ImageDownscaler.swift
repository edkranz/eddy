import UIKit

enum ImageDownscaler {
    /// Decodes any UIKit-readable image (JPEG, HEIC, PNG), applies orientation, fits the long edge to
    /// `maxDimension` and re-encodes as JPEG. Re-encoding drops EXIF metadata, including GPS. Pure and thread-safe:
    /// `PhotoUploader.importPhoto` runs it off the main actor.
    nonisolated static func jpeg(from data: Data, maxDimension: CGFloat = 2048, quality: CGFloat = 0.8) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let target = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: quality)
    }
}
