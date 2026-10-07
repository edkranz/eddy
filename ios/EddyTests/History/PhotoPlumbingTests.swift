import Foundation
import SwiftData
import Testing
import UIKit
@testable import Eddy

private let uploadedJSON = Data(#"""
{"photo":{"id":"0192f0c0-0000-7000-8000-00000000000a","r2_key":"photos/u/x.jpg","pose":"front","at":"2026-09-30T07:00:00.000Z","created_at":"2026-09-30T07:00:01.000Z","updated_at":"2026-09-30T07:00:01.000Z","deleted_at":null,"server_seq":12}}
"""#.utf8)

@MainActor
struct PhotoPlumbingTests {
    private func tempStore() -> PhotoStore {
        PhotoStore(directory: FileManager.default.temporaryDirectory.appending(path: "eddy-tests-\(UUID().uuidString)"))
    }

    @Test func multipartBodyHasFieldsFileAndClosingBoundary() {
        var form = MultipartForm(boundary: "B")
        form.addField("pose", "front")
        form.addFile("file", filename: "a.jpg", mimeType: "image/jpeg", data: Data([0xFF, 0xD8]))
        var expected = Data("--B\r\nContent-Disposition: form-data; name=\"pose\"\r\n\r\nfront\r\n".utf8)
        expected += Data("--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        expected += Data([0xFF, 0xD8])
        expected += Data("\r\n--B--\r\n".utf8)
        #expect(form.finalized() == expected)
        #expect(form.contentType == "multipart/form-data; boundary=B")
    }

    @Test func uploadSendsMultipartAndDecodesTheRow() async throws {
        let transport = MockTransport { _ in (201, uploadedJSON, ["Content-Type": "application/json"]) }
        let id = UUID(uuidString: "0192F0C0-0000-7000-8000-00000000000A")!
        let photo = try await PhotoAPI(transport: transport)
            .upload(id: id, pose: "front", at: try RepoFixtures.isoDate("2026-09-30T07:00:00.000Z"), jpeg: Data([1, 2, 3]))
        #expect(photo.r2Key == "photos/u/x.jpg")
        #expect(photo.serverSeq == 12)

        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.test/v1/photos")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("name=\"id\"\r\n\r\n0192f0c0-0000-7000-8000-00000000000a\r\n"))
        #expect(body.contains("name=\"pose\"\r\n\r\nfront\r\n"))
        #expect(body.contains("name=\"at\"\r\n\r\n2026-09-30T07:00:00.000Z\r\n"))
        #expect(body.contains("filename=\"0192f0c0-0000-7000-8000-00000000000a.jpg\"\r\nContent-Type: image/jpeg"))
    }

    @Test func uploadSurfacesHTTPErrors() async {
        let transport = MockTransport { _ in (400, Data(), [:]) }
        await #expect(throws: PhotoAPIError.http(400)) {
            _ = try await PhotoAPI(transport: transport).upload(id: UUID(), pose: "front", at: .now, jpeg: Data())
        }
    }

    @Test func downscalesTheLongEdgeAndRejectsNonImages() throws {
        let out = try #require(ImageDownscaler.jpeg(from: TestImages.jpeg(width: 4000, height: 3000)))
        #expect(UIImage(data: out)?.size == CGSize(width: 2048, height: 1536))
        let small = try #require(ImageDownscaler.jpeg(from: TestImages.jpeg(width: 800, height: 600)))
        #expect(UIImage(data: small)?.size == CGSize(width: 800, height: 600))
        #expect(ImageDownscaler.jpeg(from: Data("not an image".utf8)) == nil)
    }

    @Test func imageLoaderUsesTheCacheThenDownloadsAndCaches() async throws {
        let store = tempStore()
        let cachedId = UUID()
        try store.save(Data([9]), id: cachedId)
        let remoteId = UUID()
        let transport = MockTransport { _ in (200, Data([7, 7]), ["Content-Type": "image/jpeg"]) }
        let api = PhotoAPI(transport: transport)

        #expect(await PhotoImageLoader.data(for: cachedId, isUploaded: true, api: api, store: store) == Data([9]))
        #expect(transport.requests.isEmpty)
        #expect(await PhotoImageLoader.data(for: remoteId, isUploaded: true, api: api, store: store) == Data([7, 7]))
        #expect(store.load(id: remoteId) == Data([7, 7]))
        #expect(transport.requests.first?.url?.absoluteString == "https://api.test/v1/photos/\(remoteId.uuidString.lowercased())")
        #expect(await PhotoImageLoader.data(for: UUID(), isUploaded: false, api: api, store: store) == nil)
    }

    @Test func storageUnavailableIsItsOwnError() async {
        let body = Data(#"{"error":{"code":"storage_unavailable","message":"Photo storage is not set up yet"}}"#.utf8)
        let transport = MockTransport { _ in (503, body, [:]) }
        let api = PhotoAPI(transport: transport)
        await #expect(throws: PhotoAPIError.storageUnavailable) {
            _ = try await api.upload(id: UUID(), pose: "front", at: .now, jpeg: Data())
        }
        await #expect(throws: PhotoAPIError.storageUnavailable) { _ = try await api.download(id: UUID()) }
        #expect(PhotoAPIError.storageUnavailable.localizedDescription == "Photo storage not set up yet")
    }

    @Test func uploaderReportsStorageUnavailableAndKeepsThePhotoPending() async throws {
        let container = try ModelContainer(for: ProgressPhoto.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let body = Data(#"{"error":{"code":"storage_unavailable","message":"Photo storage is not set up yet"}}"#.utf8)
        let uploader = PhotoUploader(api: PhotoAPI(transport: MockTransport { _ in (503, body, [:]) }), store: tempStore())
        let photo = try await uploader.importPhoto(TestImages.jpeg(width: 300, height: 400), pose: "front", at: .now, in: context)
        #expect(await uploader.uploadPending(in: context) == 0)
        #expect(uploader.storageUnavailable)
        #expect(photo.isUploaded == false)
    }

    @Test func uploaderKeepsFailedUploadsPending() async throws {
        let container = try ModelContainer(for: ProgressPhoto.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let store = tempStore()
        let transport = MockTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if body.contains("name=\"pose\"\r\n\r\nback\r\n") { return (500, Data(), [:]) }
            return (201, uploadedJSON, [:])
        }
        let uploader = PhotoUploader(api: PhotoAPI(transport: transport), store: store)

        let front = try await uploader.importPhoto(TestImages.jpeg(width: 3000, height: 4000), pose: "front", at: .now, in: context)
        let back = try await uploader.importPhoto(TestImages.jpeg(width: 300, height: 400), pose: "back", at: .now, in: context)
        #expect(front.isUploaded == false)
        #expect(UIImage(data: try #require(store.load(id: front.id)))?.size.height == 2048)

        let uploaded = await uploader.uploadPending(in: context)
        #expect(uploaded == 1)
        #expect(front.isUploaded && front.r2Key == "photos/u/x.jpg" && front.serverSeq == 12 && front.needsSync == false)
        #expect(back.isUploaded == false)
    }

    @Test func importRejectsNonImages() async throws {
        let container = try ModelContainer(for: ProgressPhoto.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let uploader = PhotoUploader(api: PhotoAPI(transport: MockTransport { _ in (500, Data(), [:]) }), store: tempStore())
        await #expect(throws: PhotoImportError.unreadableImage) {
            _ = try await uploader.importPhoto(Data("nope".utf8), pose: "front", at: .now, in: container.mainContext)
        }
    }

    // MARK: perf M5

    @Test func thumbnailsAreDecodedDownsampled() async throws {
        let big = try #require(await PhotoDecoding.decode(TestImages.jpeg(width: 1536, height: 2048),
                                                          maxPixels: PhotoDecoding.thumbnailPixels))
        #expect(big.size.height == 600)
        #expect(big.size.width == 450)
        let small = try #require(PhotoDecoding.image(TestImages.jpeg(width: 300, height: 400), maxPixels: 600))
        #expect(small.size.height == 400)                // never scaled up
        #expect(PhotoDecoding.image(Data("nope".utf8), maxPixels: 600) == nil)

        let id = UUID()
        PhotoDecoding.thumbnails.store(big, for: id)
        #expect(PhotoDecoding.thumbnails.image(for: id) === big)
        PhotoDecoding.thumbnails.removeAll()
        #expect(PhotoDecoding.thumbnails.image(for: id) == nil)
    }

    @Test func removeAllDeletesEveryCachedPhoto() throws {
        let store = tempStore()
        let id = UUID()
        try store.save(Data([1]), id: id)
        try store.removeAll()
        #expect(store.load(id: id) == nil)
        try store.removeAll()   // a missing directory is fine
    }

    @Test func aPhotoDeletedDuringItsUploadStaysDeletedAndKeepsItsTombstoneQueued() async throws {
        let container = try ModelContainer(for: ProgressPhoto.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let store = tempStore()
        let setup = PhotoUploader(api: PhotoAPI(transport: MockTransport { _ in (500, Data(), [:]) }), store: store)
        let photo = try await setup.importPhoto(TestImages.jpeg(width: 30, height: 40), pose: "front", at: .now, in: context)
        let id = photo.id

        // The user deletes the photo while its upload is in flight; the server still answers 201.
        let transport = DeletingTransport(container: container, store: store, photoId: id, body: uploadedJSON)
        let uploader = PhotoUploader(api: PhotoAPI(transport: transport), store: store)
        #expect(await uploader.uploadPending(in: context) == 0)

        let after = try #require(try ProgressPhoto.find(id: id, in: context))
        #expect(after.deletedAt != nil)
        #expect(after.needsSync)   // the tombstone still gets pushed
        #expect(store.load(id: id) == nil)
    }

    @Test func deleteTombstonesThePhotoAndRemovesTheCachedFile() async throws {
        let container = try ModelContainer(for: ProgressPhoto.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = tempStore()
        let uploader = PhotoUploader(api: PhotoAPI(transport: MockTransport { _ in (500, Data(), [:]) }), store: store)
        let photo = try await uploader.importPhoto(TestImages.jpeg(width: 30, height: 40), pose: "front", at: .now, in: container.mainContext)
        try uploader.delete(photo, in: container.mainContext)
        #expect(photo.deletedAt != nil && photo.needsSync)
        #expect(store.load(id: photo.id) == nil)
    }
}

/// Deletes the photo (as the user would, on the main actor) while the upload request is in flight.
private struct DeletingTransport: AuthorizedTransport {
    let container: ModelContainer
    let store: PhotoStore
    let photoId: UUID
    let body: Data
    let baseURL = URL(string: "https://api.test")!

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let id = photoId
        let container = container
        let store = store
        await MainActor.run {
            let context = container.mainContext
            if let photo = try? ProgressPhoto.find(id: id, in: context) {
                try? PhotoUploader(api: PhotoAPI(transport: MockTransport { _ in (500, Data(), [:]) }),
                                   store: store).delete(photo, in: context)
            }
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!)
    }
}
