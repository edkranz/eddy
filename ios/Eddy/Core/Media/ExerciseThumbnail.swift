import SwiftUI

/// Small still for exercise cards: a YouTube clip's poster, else the first still. Never the ExerciseDB GIF (too low
/// quality to read at thumbnail size).
enum ExerciseThumbnail {
    static func url(for items: [MediaItem]) -> URL? {
        let playable = items.filter(DefaultExerciseMediaProvider.isPlayable)
        if let video = playable.first(where: { $0.kind == .video }), let id = video.videoId {
            return URL(string: "https://img.youtube.com/vi/\(id)/hqdefault.jpg")
        }
        if let still = playable.first(where: { $0.kind == .image }) { return URL(string: still.url) }
        return nil
    }
}

/// Square thumbnail in grayscale (Grey Ledger decision 4: colour stays on the exercise page); a neutral placeholder
/// when there is no media.
struct ExerciseThumbnailView: View {
    let url: URL?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Rectangle().fill(.cell)
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .grayscale(1)
        .clipped()
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: "dumbbell.fill").font(.eddyIcon(size: size * 0.4)).foregroundStyle(.ink2)
    }
}
