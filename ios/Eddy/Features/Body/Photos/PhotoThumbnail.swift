import SwiftUI
import UIKit

struct PhotoThumbnail: View {
    let photo: ProgressPhoto
    let api: PhotoAPI
    @State private var image: UIImage?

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
                Text(photo.at.formatted(date: .abbreviated, time: .omitted))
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
                let uploaded = photo.isUploaded
                if let data = await PhotoImageLoader.data(for: id, isUploaded: uploaded, api: api, store: .shared) {
                    image = UIImage(data: data)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(photo.pose.capitalized) photo, \(photo.at.formatted(date: .abbreviated, time: .omitted))")
    }
}
