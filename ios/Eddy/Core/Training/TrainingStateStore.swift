import Foundation
import Observation

/// Fetches GET /v1/training-state and caches the last good response on disk so the
/// Recovery screen works offline, labelled "as of <time>" (spec §6).
@MainActor
@Observable
final class TrainingStateStore {
    nonisolated static let path = "/v1/training-state"
    nonisolated static let staleAfter: TimeInterval = 15 * 60
    nonisolated static var defaultCacheURL: URL {
        URL.applicationSupportDirectory.appending(path: "training-state.json")
    }

    private(set) var state: TrainingState?
    private(set) var isRefreshing = false
    private(set) var lastError: String?

    @ObservationIgnored private let fetch: @Sendable () async throws -> Data
    @ObservationIgnored private let cacheURL: URL

    init(fetch: @escaping @Sendable () async throws -> Data, cacheURL: URL = TrainingStateStore.defaultCacheURL) {
        self.fetch = fetch
        self.cacheURL = cacheURL
        loadCached()
    }

    func loadCached() {
        guard let data = try? Data(contentsOf: cacheURL) else { return }
        state = try? TrainingState.decode(data)
    }

    /// Fetch, decode, cache. On failure the cached state is kept and `lastError` is set.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let data = try await fetch()
            let decoded = try TrainingState.decode(data)
            state = decoded
            lastError = nil
            try? FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Sign-out or a different account: forget the state and delete the cached file.
    func clear() {
        state = nil
        lastError = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    func isStale(now: Date = .now) -> Bool {
        guard let state else { return true }
        return now.timeIntervalSince(state.asOf) > Self.staleAfter
    }

    var recoveryById: [String: Double] {
        Dictionary((state?.muscles ?? []).map { ($0.id, $0.recoveryPct) }, uniquingKeysWith: { a, _ in a })
    }

    var musclesById: [String: TrainingState.MuscleState] {
        Dictionary((state?.muscles ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func next(for exerciseId: String) -> TrainingState.ExerciseNext? {
        state?.exercisesNext.first { $0.exerciseId == exerciseId }
    }
}
