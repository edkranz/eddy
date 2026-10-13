import SwiftUI
import UIKit

struct PhotoCompareView: View {
    let older: ProgressPhoto
    let newer: ProgressPhoto
    let api: PhotoAPI
    @Environment(AppModel.self) private var app

    enum Mode: String, CaseIterable, Identifiable {
        case sideBySide = "Side by side"
        case slider = "Slider"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .sideBySide
    @State private var olderImage: UIImage?
    @State private var newerImage: UIImage?
    @State private var split: CGFloat = 0.5

    var body: some View {
        VStack(spacing: 12) {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            switch mode {
            case .sideBySide:
                HStack(spacing: 4) {
                    labeled(olderImage, older.at)
                    labeled(newerImage, newer.at)
                }
            case .slider:
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        picture(olderImage)
                        picture(newerImage)
                            .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * split) }
                        Rectangle()
                            .fill(.paper)
                            .frame(width: 2)
                            .offset(x: geo.size.width * split - 1)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        split = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                    })
                }
                Slider(value: $split)
                    .padding(.horizontal)
                    .accessibilityLabel("Comparison position")
            }

            Text("\(older.at.eddyDate(in: app.timeZone)) → \(newer.at.eddyDate(in: app.timeZone))")
                .font(.eddy(.caption))
                .foregroundStyle(.ink2)
        }
        .padding(.vertical)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .eddyScreen()
        .navigationTitle("Compare")
        .diagnosticsScreen("Photo compare")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Both at once, each decoded off the main actor.
            let (olderId, olderUploaded, newerId, newerUploaded) = (older.id, older.isUploaded, newer.id, newer.isUploaded)
            async let olderLoaded = Self.load(olderId, uploaded: olderUploaded, api: api)
            async let newerLoaded = Self.load(newerId, uploaded: newerUploaded, api: api)
            (olderImage, newerImage) = await (olderLoaded, newerLoaded)
        }
    }

    private static func load(_ id: UUID, uploaded: Bool, api: PhotoAPI) async -> UIImage? {
        guard let data = await PhotoImageLoader.data(for: id, isUploaded: uploaded, api: api, store: .shared) else { return nil }
        return await PhotoDecoding.decode(data, maxPixels: PhotoDecoding.screenPixels)
    }

    private func picture(_ image: UIImage?) -> some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func labeled(_ image: UIImage?, _ date: Date) -> some View {
        VStack(spacing: 4) {
            picture(image)
            Text(date.eddyDate(in: app.timeZone)).font(.eddy(.caption))
        }
    }
}
