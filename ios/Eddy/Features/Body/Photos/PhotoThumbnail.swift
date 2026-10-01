import SwiftUI
import UIKit

struct PhotoThumbnail: View {
    let photo: ProgressPhoto
    let api: PhotoAPI
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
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
                Text(photo.at.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .padding(4)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }
            .overlay(alignment: .topLeading) {
                if !photo.isUploaded {
                    Image(systemName: "icloud.slash")
                        .padding(6)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Not uploaded yet")
                }
            }
            .task(id: photo.id) {
                let id = photo.id
                let uploaded = photo.isUploaded
                if let data = await PhotoImageLoader.data(for: id, isUploaded: uploaded, api: api, store: .shared) {
                    image = UIImage(data: data)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(photo.pose.capitalized) photo, \(photo.at.formatted(date: .abbreviated, time: .omitted))")
    }
}
