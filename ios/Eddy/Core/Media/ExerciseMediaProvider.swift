import Foundation

extension MediaItem {
    /// e.g. "ExerciseDB, non-commercial". Shown under the media (licence obligation, spec §4).
    var attribution: String? {
        let parts = [credit, license].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Swappable media source (spec §10 Core). The default reads seed media (`exercises.media`); a future provider can
/// stream or substitute licensed media before a commercial release (spec §15).
protocol ExerciseMediaProvider: Sendable {
    func preferred(from items: [MediaItem]) -> MediaItem?
}

struct DefaultExerciseMediaProvider: ExerciseMediaProvider {
    /// A YouTube clip, then free-exercise-db stills, then the ExerciseDB GIF last (tiny, about two frames).
    static let rank: [MediaItem.Kind: Int] = [.video: 0, .image: 1, .gif: 2]

    /// Ties keep the seed order. Skipped: unknown kinds, GIFs and stills without an absolute URL, and videos the app
    /// cannot play (only YouTube clips with a valid id play).
    func preferred(from items: [MediaItem]) -> MediaItem? {
        items.enumerated()
            .filter { Self.isPlayable($0.element) }
            .min { a, b in
                let ra = Self.rank[a.element.kind] ?? .max, rb = Self.rank[b.element.kind] ?? .max
                return ra == rb ? a.offset < b.offset : ra < rb
            }?
            .element
    }

    static func isPlayable(_ item: MediaItem) -> Bool {
        switch item.kind {
        case .gif, .image: URL(string: item.url)?.scheme?.hasPrefix("http") == true
        case .video: item.source == "youtube" && item.videoId.map(YouTubeEmbed.isValidId) == true
        default: false
        }
    }
}
