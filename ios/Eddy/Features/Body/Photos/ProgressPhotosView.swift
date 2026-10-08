import PhotosUI
import SwiftData
import SwiftUI

private struct PendingPhoto: Identifiable {
    let id = UUID()
    let data: Data
}

struct ProgressPhotosView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<ProgressPhoto> { $0.deletedAt == nil }, sort: \ProgressPhoto.at, order: .reverse)
    private var photos: [ProgressPhoto]
    @State private var pickerItem: PhotosPickerItem?
    @State private var pending: PendingPhoto?
    @State private var selection: [UUID] = []
    @State private var comparing = false
    @State private var errorMessage: String?

    private var api: PhotoAPI { PhotoAPI(transport: app.api) }
    private var uploader: PhotoUploader { PhotoUploader(api: api) }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 4)], spacing: 4) {
                ForEach(photos, id: \.id) { photo in
                    PhotoThumbnail(photo: photo, api: api)
                        .overlay(alignment: .topTrailing) {
                            if selection.contains(photo.id) {
                                EddyCheckboxBox(isOn: true)
                                    .padding(2)
                            }
                        }
                        .onTapGesture { selection = PhotoSelection.toggle(photo.id, in: selection) }
                        .contextMenu {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(photo) }.eddyMenuTint()
                        }
                        .accessibilityAddTraits(selection.contains(photo.id) ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(4)
        }
        .overlay {
            if photos.isEmpty {
                EddyEmptyState(title: "No progress photos", systemImage: "camera",
                               message: "Add a photo to start comparing over time.")
            }
        }
        .navigationTitle(BodySegment.photos.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Add photo", systemImage: "plus")
                }
                .eddyBarKey()
            }
            .eddyBarKeys()
            ToolbarItem(placement: .bottomBar) {
                Button("Compare (\(selection.count)/2)") { comparing = true }
                    .eddyBarKey(.primary)
                    .disabled(selection.count != 2)
            }
            .eddyBarKeys()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .sheet(item: $pending) { item in
            NewPhotoSheet(data: item.data) { pose, at in save(item.data, pose: pose, at: at) }.presentationBackground(.paper)
        }
        .navigationDestination(isPresented: $comparing) {
            let chosen = photos.filter { selection.contains($0.id) }
            if chosen.count == 2 {
                let pair = PhotoSelection.ordered(chosen[0], chosen[1], by: \.at)
                PhotoCompareView(older: pair.older, newer: pair.newer, api: api)
            }
        }
        .alert("Photo problem", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task { await upload() }
    }

    /// Uploads pending photos; says so when the server has no photo storage yet (the photos stay on this iPhone).
    private func upload() async {
        let uploader = self.uploader
        await uploader.uploadPending(in: context)
        if uploader.storageUnavailable {
            errorMessage = "Photo storage isn't set up. Photos stay on this iPhone until it is."
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        defer { pickerItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                errorMessage = "That photo couldn't be read."
                return
            }
            pending = PendingPhoto(data: data)
        } catch {
            errorMessage = "That photo couldn't be loaded. \(error.localizedDescription)"
        }
    }

    private func save(_ data: Data, pose: String, at: Date) {
        let uploader = self.uploader
        Task {
            do {
                try await uploader.importPhoto(data, pose: pose, at: at, in: context)
                await upload()
            } catch {
                errorMessage = "That photo couldn't be read."
            }
        }
    }

    private func delete(_ photo: ProgressPhoto) {
        try? uploader.delete(photo, in: context)
        selection.removeAll { $0 == photo.id }
        app.requestSync()
    }
}
