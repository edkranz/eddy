import SwiftUI
import UIKit

struct PhotoThumbnail: View {
    let photo: ProgressPhoto
    let api: PhotoAPI
    @Environment(AppModel.self) private var app
    /// From the shared cache when this photo was decoded before (scrolling back, returning to the screen).
    @State private var image: UIImage?

    init(photo: ProgressPhoto, api: PhotoAPI) {
        self.photo = photo
        self.api = api
        _image = State(initialValue: PhotoDecoding.thumbnails.image(for: photo.id))
    }

    var body: some View {
        Rectangle().fill(.cell)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                Text(photo.at.eddyDate(in: app.timeZone))
                    .font(.eddy(.caption))
                    .padding(4)
                    .background(.paper)
                    .padding(4)
            }
            .overlay(alignment: .topLeading) {
                if !photo.isUploaded {
                    Image(systemName: "icloud.slash")
                        .padding(6)
                        .foregroundStyle(.ink2)
                        .accessibilityLabel("Not uploaded yet")
                }
            }
            .task(id: photo.id) {
                let id = photo.id
                if let cached = PhotoDecoding.thumbnails.image(for: id) {
                    image = cached
                    return
                }
                let uploaded = photo.isUploaded
                // A ~600 px thumbnail decoded off the main actor, not the 2048 px JPEG decoded while drawing.
                if let data = await PhotoImageLoader.data(for: id, isUploaded: uploaded, api: api, store: .shared),
                   let thumbnail = await PhotoDecoding.decode(data, maxPixels: PhotoDecoding.thumbnailPixels) {
                    PhotoDecoding.thumbnails.store(thumbnail, for: id)
                    image = thumbnail
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(photo.pose.capitalized) photo, \(photo.at.eddyDate(in: app.timeZone))")
    }
}
