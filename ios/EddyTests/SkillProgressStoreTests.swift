import Foundation
import Testing
@testable import Eddy

extension SkillProgressDTO {
    static func fixture(pct: Int, ready: Bool = false, step: String = "planche-tuck") -> SkillProgressDTO {
        SkillProgressDTO(
            asOf: "2026-09-30T21:00:00.000Z", currentStepId: step, nextStepId: "planche-advanced-tuck",
            progressPct: pct, readyToAdvance: ready, stalled: false, trend: "up",
            bestRecent: .init(at: "2026-09-29T21:00:00.000Z", pct: pct, met: ready, summary: "3 × 11 s of 3 × 15 s"),
            history: [], advances14d: 0
        )
    }
}

@MainActor
struct SkillProgressStoreTests {
    @Test func decodesTheBackendShape() throws {
        let json = """
        {"as_of":"2026-09-30T21:00:00.000Z","skill":{"id":"planche","name":"Planche","kind":"strength","straight_arm":true,"description":"x"},
         "goal":null,"current_step_id":"planche-tuck","next_step_id":"planche-advanced-tuck","progress_pct":73,
         "ready_to_advance":false,"stalled":false,"trend":null,
         "best_recent":{"at":"2026-09-29T21:00:00.000Z","pct":73,"met":false,"summary":"3 × 11 s of 3 × 15 s"},
         "history":[{"at":"2026-09-29T21:00:00.000Z","pct":73,"met":false,"summary":"3 × 11 s of 3 × 15 s"}],
         "measurements":[],"advances_14d":0,"steps":[]}
        """
        let dto = try JSONDecoder().decode(SkillProgressDTO.self, from: Data(json.utf8))
        #expect(dto.progressPct == 73)
        #expect(dto.bestRecent?.summary == "3 × 11 s of 3 × 15 s")
        #expect(dto.history.count == 1)
        #expect(dto.trend == nil)
    }

    @Test func refreshCachesToDiskAndSurvivesGoingOffline() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let dto = SkillProgressDTO.fixture(pct: 73)
        let online = SkillProgressStore(fetch: { _ in dto }, cacheDirectory: dir)
        await online.refresh("planche")
        #expect(online.cached("planche") == dto)
        #expect(online.lastError == nil)

        let offline = SkillProgressStore(fetch: { _ in throw URLError(.notConnectedToInternet) }, cacheDirectory: dir)
        #expect(offline.cached("planche") == nil)
        offline.loadCached(["planche", "front-lever"])
        #expect(offline.cached("planche") == dto)
        #expect(offline.cached("front-lever") == nil)
        await offline.refresh("planche")
        #expect(offline.cached("planche") == dto)
        #expect(offline.lastError != nil)
    }

    /// Sign-out (and a different account claiming the store) must not leave another user's progress on disk.
    @Test func clearForgetsProgressAndDeletesTheCache() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let store = SkillProgressStore(fetch: { _ in SkillProgressDTO.fixture(pct: 50) }, cacheDirectory: dir)
        await store.refresh("planche")
        #expect(store.cached("planche") != nil)
        store.clear()
        #expect(store.cached("planche") == nil)
        let reopened = SkillProgressStore(fetch: { _ in throw URLError(.notConnectedToInternet) }, cacheDirectory: dir)
        reopened.loadCached(["planche"])
        #expect(reopened.cached("planche") == nil)
    }

    @Test func endpointEscapesTheSkillId() {
        #expect(Endpoints.skillProgress(skillId: "planche").path == "/v1/skills/planche/progress")
        #expect(Endpoints.skillProgress(skillId: "a b").path == "/v1/skills/a%20b/progress")
        #expect(Endpoints.skillProgress(skillId: "planche").method == .get)
    }
}
