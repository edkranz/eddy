import SwiftUI

struct ExerciseMediaView: View {
    let items: [MediaItem]
    var provider: any ExerciseMediaProvider = DefaultExerciseMediaProvider()
    @State private var gif: DecodedGIF?
    @State private var failed = false

    var body: some View {
        if let item = provider.preferred(from: items), let url = URL(string: item.url) {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if item.kind == .gif {
                        if let gif {
                            AnimatedGIFView(gif: gif)
                        } else if failed {
                            Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    } else {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            ProgressView()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .task(id: item.url) {
                    guard item.kind == .gif else { return }
                    await loadGIF(url)
                }
                .accessibilityLabel("Exercise demonstration")
                if let attribution = item.attribution {
                    Text(attribution).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func loadGIF(_ url: URL) async {
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            gif = GIFDecoder.decode(data)
            failed = gif == nil
        } catch {
            failed = true
        }
    }
}
