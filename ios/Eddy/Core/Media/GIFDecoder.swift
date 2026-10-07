import ImageIO
import UIKit

struct DecodedGIF {
    let frames: [UIImage]
    let duration: TimeInterval
}

/// Pure and thread-safe: `ExerciseMediaView` decodes off the main actor.
enum GIFDecoder {
    nonisolated static func decode(_ data: Data) -> DecodedGIF? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var frames: [UIImage] = []
        var duration: TimeInterval = 0
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: image))
            duration += frameDelay(source, index)
        }
        return frames.isEmpty ? nil : DecodedGIF(frames: frames, duration: duration)
    }

    /// Browsers treat delays under 20 ms as 100 ms; do the same.
    nonisolated private static func frameDelay(_ source: CGImageSource, _ index: Int) -> TimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return 0.1 }
        let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
            ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }
}
