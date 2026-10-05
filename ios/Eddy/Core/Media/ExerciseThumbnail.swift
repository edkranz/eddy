import SwiftUI

/// Small still for exercise cards: a still image, else a GIF's first frame, else a YouTube clip's poster.
enum ExerciseThumbnail {
    static func url(for items: [MediaItem]) -> URL? {
        let playable = items.filter(DefaultExerciseMediaProvider.isPlayable)
        if let still = playable.first(where: { $0.kind == .image }) { return URL(string: still.url) }
        if let gif = playable.first(where: { $0.kind == .gif }) { return URL(string: gif.url) }
        if let video = playable.first(where: { $0.kind == .video }), let id = video.videoId {
            return URL(string: "https://img.youtube.com/vi/\(id)/hqdefault.jpg")
        }
        return nil
    }
}

/// Rounded square thumbnail; a neutral placeholder when there is no media.
struct ExerciseThumbnailView: View {
    let url: URL?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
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
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: "dumbbell.fill").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
    }
}
