import Foundation
import Observation

/// The part of `SkillProgress` (backend/src/shared/skills.ts) the app displays.
struct SkillProgressDTO: Codable, Sendable, Equatable {
    struct Score: Codable, Sendable, Equatable {
        let at: String
        let pct: Int
        let met: Bool
        let summary: String
    }

    let asOf: String
    let currentStepId: String?
    let nextStepId: String?
    let progressPct: Int
    let readyToAdvance: Bool
    let stalled: Bool
    let trend: String?
    let bestRecent: Score?
    let history: [Score]
    let advances14d: Int

    enum CodingKeys: String, CodingKey {
        case stalled, trend, history
        case asOf = "as_of"
        case currentStepId = "current_step_id"
        case nextStepId = "next_step_id"
        case progressPct = "progress_pct"
        case readyToAdvance = "ready_to_advance"
        case bestRecent = "best_recent"
        case advances14d = "advances_14d"
    }
}

@MainActor
@Observable
final class SkillProgressStore {
    typealias Fetch = @Sendable (String) async throws -> SkillProgressDTO

    private(set) var progress: [String: SkillProgressDTO] = [:]
    private(set) var lastError: String?
    private let fetch: Fetch
    private let cacheDirectory: URL

    init(fetch: @escaping Fetch, cacheDirectory: URL = SkillProgressStore.defaultCacheDirectory) {
        self.fetch = fetch
        self.cacheDirectory = cacheDirectory
    }

    static let defaultCacheDirectory = URL.cachesDirectory.appending(path: "skill-progress", directoryHint: .isDirectory)

    static func live(api: APIClient, cacheDirectory: URL = defaultCacheDirectory) -> SkillProgressStore {
        SkillProgressStore(fetch: { skillId in try await api.send(Endpoints.skillProgress(skillId: skillId)) },
                           cacheDirectory: cacheDirectory)
    }

    func cached(_ skillId: String) -> SkillProgressDTO? {
        progress[skillId]
    }

    /// Loads disk-cached responses for skills not yet in memory (offline start).
    func loadCached(_ skillIds: [String]) {
        for id in skillIds where progress[id] == nil {
            if let dto = readDisk(id) { progress[id] = dto }
        }
    }

    /// Forgets every response and deletes the disk cache (sign-out, or another account taking over the store).
    func clear() {
        progress = [:]
        lastError = nil
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    func refresh(_ skillId: String) async {
        do {
            let dto = try await fetch(skillId)
            progress[skillId] = dto
            lastError = nil
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(dto).write(to: fileURL(skillId), options: .atomic)
        } catch {
            lastError = error.localizedDescription
            if progress[skillId] == nil, let dto = readDisk(skillId) { progress[skillId] = dto }
        }
    }

    private func readDisk(_ skillId: String) -> SkillProgressDTO? {
        guard let data = try? Data(contentsOf: fileURL(skillId)) else { return nil }
        return try? JSONDecoder().decode(SkillProgressDTO.self, from: data)
    }

    private func fileURL(_ skillId: String) -> URL {
        // Skill ids are slugs; anything else is reduced to a safe file name.
        let safe = skillId.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return cacheDirectory.appending(path: "\(String(safe)).json")
    }
}
