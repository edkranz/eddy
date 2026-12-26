import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
import WebKit
@testable import Eddy

@MainActor
struct ExerciseMediaTests {
    let provider = DefaultExerciseMediaProvider()

    static let youtube = MediaItem(kind: .video, url: "https://www.youtube.com/watch?v=7p-Ma0eksaY", credit: "Stick Mobility",
                                   license: nil, source: "youtube", videoId: "7p-Ma0eksaY", title: "Shoulder dislocates")

    /// A YouTube clip, then free-exercise-db stills, then the (low-quality) ExerciseDB GIF last.
    @Test func prefersYouTubeThenStillThenGif() {
        let image = MediaItem(kind: .image, url: "https://raw.githubusercontent.com/x/0.jpg", credit: nil, license: nil)
        let gif = MediaItem(kind: .gif, url: "https://static.exercisedb.dev/media/b1.gif", credit: "ExerciseDB", license: "non-commercial")
        let youtube = Self.youtube
        #expect(provider.preferred(from: [gif, image, youtube]) == youtube)
        #expect(provider.preferred(from: [gif, image]) == image)
        #expect(provider.preferred(from: [gif]) == gif)
        #expect(provider.preferred(from: []) == nil)
    }

    /// A video the app cannot play (not YouTube, or no valid id) and unknown kinds never win; bad URLs are skipped.
    @Test func skipsUnplayableItems() {
        let broken = MediaItem(kind: .gif, url: "", credit: nil, license: nil)
        let relative = MediaItem(kind: .gif, url: "media/b1.gif", credit: nil, license: nil)
        let mp4 = MediaItem(kind: .video, url: "https://example.com/v.mp4", credit: nil, license: nil, source: "vimeo")
        let badId = MediaItem(kind: .video, url: "", credit: nil, license: nil, source: "youtube", videoId: "x\"><script>")
        let model = MediaItem(kind: MediaItem.Kind(rawValue: "model3d"), url: "https://example.com/a.usdz", credit: nil, license: nil)
        let image = MediaItem(kind: .image, url: "https://example.com/a.jpg", credit: nil, license: nil)
        #expect(provider.preferred(from: [broken, relative, mp4, badId, model, image]) == image)
        #expect(provider.preferred(from: [mp4, model]) == nil)
    }

    /// One unknown or malformed entry must not drop the rest of the array (or the exercise).
    @Test func decodingToleratesUnknownKindsSourcesAndJunk() throws {
        let json: JSONValue = .array([
            .object(["kind": .string("hologram"), "source": .string("future"), "url": .string("https://x/y")]),
            .string("junk"),
            .object(["source": .string("no-kind")]),
            .object(["kind": .string("video"), "source": .string("youtube"), "video_id": .string("7p-Ma0eksaY"),
                     "start_s": .number(5), "end_s": .number(20), "title": .string("T"), "credit": .string("C")]),
            .object(["kind": .string("gif"), "source": .string("edb_gif"), "url": .string("https://static.exercisedb.dev/media/a.gif"),
                     "credit": .string("ExerciseDB"), "license": .string("non-commercial")]),
        ])
        let items = MediaItem.decodeList(json)
        #expect(items.map(\.kind.rawValue) == ["hologram", "video", "gif"])
        #expect(items[1].videoId == "7p-Ma0eksaY")
        #expect(items[1].startS == 5 && items[1].endS == 20)
        #expect(items[1].url == "")
        #expect(MediaItem.decodeList(.string("nope")).isEmpty)
        #expect(MediaItem.decodeList(nil).isEmpty)

        let exercise = Exercise(id: "x", name: "X")
        exercise.update(from: ["id": .string("x"), "name": .string("X"), "media": json])
        #expect(exercise.media.count == 3)
    }

    /// Custom exercises sync their media; an item round-trips without gaining keys.
    @Test func encodingKeepsOnlyPresentKeys() throws {
        let encoded = try JSONValue.encode(Self.youtube)
        #expect(encoded == .object([
            "kind": .string("video"), "url": .string("https://www.youtube.com/watch?v=7p-Ma0eksaY"),
            "credit": .string("Stick Mobility"), "source": .string("youtube"), "video_id": .string("7p-Ma0eksaY"),
            "title": .string("Shoulder dislocates"),
        ]))
        #expect(MediaItem.decodeList(.array([encoded])) == [Self.youtube])
    }

    /// Hevy-style: muted autoplay inline, looping the start–end segment, with YouTube's controls to unmute or go full screen.
    @Test func youTubeEmbedAutoplaysMutedAndLoopsTheSegment() throws {
        let html = try #require(YouTubeEmbed.html(videoId: "7p-Ma0eksaY", startS: 5, endS: 20))
        #expect(html.contains("autoplay: 1"))
        #expect(html.contains("mute: 1"))
        #expect(html.contains("loop: 1"))
        #expect(html.contains("playlist: '7p-Ma0eksaY'"))
        #expect(html.contains("seekTo(5"))           // a loop restarts at start_s, not at 0
        let plain = try #require(YouTubeEmbed.html(videoId: "7p-Ma0eksaY", startS: nil, endS: nil))
        #expect(plain.contains("seekTo(0"))
    }

    @Test func youTubeEmbedSendsOriginAndKeepsControls() throws {
        let html = try #require(YouTubeEmbed.html(videoId: "7p-Ma0eksaY", startS: 5, endS: 20))
        #expect(html.contains("https://www.youtube.com/iframe_api"))
        #expect(html.contains("videoId: '7p-Ma0eksaY'"))
        #expect(html.contains("origin: 'https://api.eddy.au'"))
        #expect(html.contains("controls: 1"))
        #expect(html.contains("playsinline: 1"))
        #expect(html.contains("start: 5"))
        #expect(html.contains("end: 20"))
        #expect(YouTubeEmbed.baseURL.absoluteString == "https://api.eddy.au/")
        #expect(YouTubeEmbed.html(videoId: "bad'id", startS: nil, endS: nil) == nil)
        #expect(YouTubeEmbed.html(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)?.contains("start:") == false)
    }

    /// Only the wrapper page and YouTube's own frames load inside the player; anything else opens outside the app.
    @Test func youTubeNavigationPolicy() {
        let base = YouTubeEmbed.baseURL
        #expect(YouTubeEmbed.allowsInPlayer(base, mainFrame: true))
        #expect(YouTubeEmbed.allowsInPlayer(URL(string: "https://www.youtube.com/embed/7p-Ma0eksaY?origin=x")!, mainFrame: false))
        #expect(YouTubeEmbed.allowsInPlayer(URL(string: "about:blank")!, mainFrame: false))
        #expect(!YouTubeEmbed.allowsInPlayer(URL(string: "https://www.youtube.com/watch?v=7p-Ma0eksaY")!, mainFrame: true))
        #expect(!YouTubeEmbed.allowsInPlayer(URL(string: "https://evil.example/x")!, mainFrame: false))
    }

    // MARK: Player cache

    final class Counter { var count = 0 }

    private func fakeCache(ttl: Duration, made: Counter) -> YouTubePlayerCache {
        YouTubePlayerCache(ttl: ttl) { _, _, _ in
            made.count += 1
            return YouTubePlayerCache.Entry(view: WKWebView(frame: .zero), coordinator: YouTubePlayerView.Coordinator())
        }
    }

    /// Closing the pane keeps the loaded player; reopening within the window reuses it instead of loading again.
    @Test func cacheReusesPlayerAfterRelease() {
        let made = Counter()
        let cache = fakeCache(ttl: .seconds(60), made: made)
        let first = cache.acquire(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        cache.release(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        let second = cache.acquire(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        #expect(first === second)
        #expect(made.count == 1)
    }

    /// A released player is dropped after the delay, and not before.
    @Test func cacheDropsPlayerAfterTtl() async throws {
        let cache = fakeCache(ttl: .milliseconds(100), made: Counter())
        _ = cache.acquire(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        cache.release(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        #expect(cache.cachedKeys.count == 1)
        try await Task.sleep(for: .milliseconds(400))
        #expect(cache.cachedKeys.isEmpty)
    }

    /// Reopening before the delay ends cancels the pending drop.
    @Test func cacheReacquireCancelsDrop() async throws {
        let cache = fakeCache(ttl: .milliseconds(100), made: Counter())
        _ = cache.acquire(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        cache.release(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        _ = cache.acquire(videoId: "7p-Ma0eksaY", startS: nil, endS: nil)
        try await Task.sleep(for: .milliseconds(400))
        #expect(cache.cachedKeys.count == 1)
    }

    /// Invalid ids are never cached.
    @Test func cacheRejectsInvalidId() {
        #expect(YouTubePlayerCache(ttl: .seconds(1)).acquire(videoId: "bad'id", startS: nil, endS: nil) == nil)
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
