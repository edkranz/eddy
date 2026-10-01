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
    static let rank: [MediaItem.Kind: Int] = [.gif: 0, .image: 1, .video: 2]

    /// GIF over image over video; ties keep the seed order. Entries without an absolute URL are skipped.
    func preferred(from items: [MediaItem]) -> MediaItem? {
        items.enumerated()
            .filter { URL(string: $0.element.url)?.scheme != nil }
            .min { a, b in
                let ra = Self.rank[a.element.kind] ?? .max, rb = Self.rank[b.element.kind] ?? .max
                return ra == rb ? a.offset < b.offset : ra < rb
            }?
            .element
    }
}
