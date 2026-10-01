import Foundation
import Testing
@testable import Eddy

final class FakeHevyAPI: HevyImportAPI {
    let log: Locked<[String]>
    let preview: HevyPreview
    init(log: Locked<[String]>, preview: HevyPreview) {
        self.log = log
        self.preview = preview
    }
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        log.mutate { $0.append("preview \(csv.count)") }
        return preview
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult {
        log.mutate { $0.append("commit \(body.mappings.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))") }
        return HevyCommitResult(importedWorkouts: 12, skippedDuplicates: 3)
    }
}

struct FailingHevyAPI: HevyImportAPI {
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        throw APIError.server(status: 400, code: "bad_request", message: "Not a Hevy export")
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult { throw APIError.transport("offline") }
}

@MainActor
struct HevyImportModelTests {
    let preview = HevyPreview(importId: "imp1", workouts: 12, sets: 300, unmatched: [
        HevyUnmatched(hevyName: "Chest Fly (Band)", suggestions: [
            HevySuggestion(exerciseId: "band-fly", name: "Band Fly", score: 0.72),
            HevySuggestion(exerciseId: "cable-fly", name: "Cable Fly", score: 0.81),
        ]),
        HevyUnmatched(hevyName: "Weird Thing", suggestions: []),
    ])

    @Test func previewPrefillsBestSuggestion() async {
        let log = Locked<[String]>([])
        let model = HevyImportModel(api: FakeHevyAPI(log: log, preview: preview)) {}
        await model.loadPreview(csv: Data("csv".utf8))
        #expect(model.preview == preview)
        #expect(model.mappings == ["Chest Fly (Band)": "cable-fly"])
        #expect(model.unmappedNames == ["Weird Thing"])
        #expect(!model.canCommit)
    }

    @Test func commitSyncsBeforeAndAfter() async {
        let log = Locked<[String]>([])
        let model = HevyImportModel(api: FakeHevyAPI(log: log, preview: preview)) { log.mutate { $0.append("sync") } }
        await model.loadPreview(csv: Data("csv".utf8))
        model.map("Weird Thing", to: "custom-1")
        #expect(model.canCommit)
        await model.commit()
        #expect(model.phase == .done(HevyCommitResult(importedWorkouts: 12, skippedDuplicates: 3)))
        #expect(log.value == ["preview 3", "sync", "commit Chest Fly (Band)=cable-fly,Weird Thing=custom-1", "sync"])
    }

    @Test func surfacesServerMessage() async {
        let model = HevyImportModel(api: FailingHevyAPI()) {}
        await model.loadPreview(csv: Data())
        #expect(model.phase == .failed("Not a Hevy export"))
        model.reset()
        #expect(model.phase == .idle)
    }
}
