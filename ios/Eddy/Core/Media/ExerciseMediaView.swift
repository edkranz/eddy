import SwiftUI

/// The exercise demo: a YouTube clip (muted, looping), else a still, else the ExerciseDB GIF, with the credit in small print.
struct ExerciseMediaView: View {
    let items: [MediaItem]
    var height: CGFloat = 220
    var provider: any ExerciseMediaProvider = DefaultExerciseMediaProvider()
    @State private var gif: DecodedGIF?
    @State private var failed = false

    var body: some View {
        if let item = provider.preferred(from: items) {
            VStack(alignment: .leading, spacing: 4) {
                media(item)
                    .frame(maxWidth: .infinity)
                    .frame(height: item.kind == .video ? max(200, height) : height)
                    .accessibilityLabel("Exercise demonstration")
                if let attribution = item.attribution {
                    Text(attribution).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func media(_ item: MediaItem) -> some View {
        switch item.kind {
        case .video:
            YouTubePlayerView(videoId: item.videoId ?? "", startS: item.startS, endS: item.endS)
                .frame(minWidth: 200, minHeight: 200)
                .clipShape(.rect(cornerRadius: 8))
                .id(item.videoId)
        case .gif:
            Group {
                if let gif {
                    AnimatedGIFView(gif: gif)
                } else if failed {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .task(id: item.url) { await loadGIF(item.url) }
        default:
            AsyncImage(url: URL(string: item.url)) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ProgressView()
            }
        }
    }

    private func loadGIF(_ string: String) async {
        guard let url = URL(string: string) else { failed = true; return }
        gif = nil
        failed = false
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            gif = GIFDecoder.decode(data)
            failed = gif == nil
        } catch {
            failed = true
        }
    }
}
