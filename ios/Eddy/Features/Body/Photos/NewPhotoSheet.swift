import SwiftUI
import UIKit

struct NewPhotoSheet: View {
    let data: Data
    var onSave: (_ pose: String, _ at: Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pose: PhotoPose = .front
    @State private var at = Date.now
    @State private var preview: UIImage?

    var body: some View {
        NavigationStack {
            Form {
                EddyListSection {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 280)
                    }
                    Picker("Pose", selection: $pose) {
                        ForEach(PhotoPose.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    DatePicker("Date", selection: $at, in: ...Date.now, displayedComponents: .date)
                }
            }
            .eddyForm()
            .navigationTitle("New photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(pose.rawValue, at)
                        dismiss()
                    }
                }
            }
            .task { preview = UIImage(data: data) }
        }
    }
}
