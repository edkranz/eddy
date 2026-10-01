import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Eddy

@MainActor
struct ExerciseMediaTests {
    let provider = DefaultExerciseMediaProvider()

    @Test func prefersGifThenImageThenVideo() {
        let image = MediaItem(kind: .image, url: "https://raw.githubusercontent.com/x/0.jpg", credit: nil, license: nil)
        let gif = MediaItem(kind: .gif, url: "https://static.exercisedb.dev/media/b1.gif", credit: "ExerciseDB", license: "non-commercial")
        let video = MediaItem(kind: .video, url: "https://example.com/v.mp4", credit: nil, license: nil)
        #expect(provider.preferred(from: [image, video, gif]) == gif)
        #expect(provider.preferred(from: [video, image]) == image)
        #expect(provider.preferred(from: [video]) == video)
        #expect(provider.preferred(from: []) == nil)
    }

    /// M1's `MediaItem.Kind` is an enum, so an unknown kind cannot reach the provider; bad URLs still can.
    @Test func skipsBadURLs() {
        let broken = MediaItem(kind: .gif, url: "", credit: nil, license: nil)
        let relative = MediaItem(kind: .gif, url: "media/b1.gif", credit: nil, license: nil)
        let image = MediaItem(kind: .image, url: "https://example.com/a.jpg", credit: nil, license: nil)
        #expect(provider.preferred(from: [broken, relative, image]) == image)
    }

    @Test func attributionJoinsCreditAndLicense() {
        #expect(MediaItem(kind: .gif, url: "u", credit: "ExerciseDB", license: "non-commercial").attribution == "ExerciseDB, non-commercial")
        #expect(MediaItem(kind: .image, url: "u", credit: nil, license: "").attribution == nil)
    }

    @Test func decodesEveryGifFrameAndItsDuration() throws {
        let decoded = try #require(GIFDecoder.decode(makeGIF(frames: 2, delay: 0.2)))
        #expect(decoded.frames.count == 2)
        #expect(abs(decoded.duration - 0.4) < 0.001)
        #expect(GIFDecoder.decode(Data("not a gif".utf8)) == nil)
    }

    @Test func zeroDelayFramesFallBackToATenthOfASecond() throws {
        let decoded = try #require(GIFDecoder.decode(makeGIF(frames: 3, delay: 0)))
        #expect(abs(decoded.duration - 0.3) < 0.001)
    }

    private func makeGIF(frames: Int, delay: Double) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for index in 0..<frames {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { ctx in
                (index.isMultiple(of: 2) ? UIColor.red : UIColor.blue).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
            CGImageDestinationAddImage(destination, image.cgImage!, properties)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
