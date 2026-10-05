import Foundation
import Testing
@testable import Eddy

struct ExerciseThumbnailTests {
    let still = MediaItem(kind: .image, url: "https://example.com/0.jpg", credit: nil, license: nil)
    let gif = MediaItem(kind: .gif, url: "https://example.com/b1.gif", credit: nil, license: nil)
    let youtube = MediaItem(kind: .video, url: "https://www.youtube.com/watch?v=7p-Ma0eksaY", credit: nil, license: nil,
                            source: "youtube", videoId: "7p-Ma0eksaY")

    /// A still is the cheapest thumbnail; a GIF's first frame next; a YouTube clip shows its poster image.
    @Test func prefersStillThenGifThenYouTubePoster() {
        #expect(ExerciseThumbnail.url(for: [youtube, gif, still]) == URL(string: "https://example.com/0.jpg"))
        #expect(ExerciseThumbnail.url(for: [youtube, gif]) == URL(string: "https://example.com/b1.gif"))
        #expect(ExerciseThumbnail.url(for: [youtube]) == URL(string: "https://img.youtube.com/vi/7p-Ma0eksaY/hqdefault.jpg"))
    }

    @Test func noPlayableMediaMeansNoThumbnail() {
        let badId = MediaItem(kind: .video, url: "", credit: nil, license: nil, source: "youtube", videoId: "nope")
        let relative = MediaItem(kind: .image, url: "media/0.jpg", credit: nil, license: nil)
        #expect(ExerciseThumbnail.url(for: [badId, relative]) == nil)
        #expect(ExerciseThumbnail.url(for: []) == nil)
    }
}
