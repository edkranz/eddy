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

    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var followUp = false
    /// Bumped by `clear()`; a fetch that started under an older generation is discarded.
    @ObservationIgnored private var generation = 0

    /// Fetch, decode, cache. On failure the cached state is kept and `lastError` is set.
    /// A call made while a fetch is in flight queues one more fetch (the running one may predate a push)
    /// and returns when that one finishes.
    func refresh() async {
        if let inFlight {
            followUp = true
            await inFlight.value
            return
        }
        let task = Task { @MainActor in
            repeat {
                followUp = false
                await fetchOnce()
            } while followUp
            // Same main-actor step as the last followUp check: a refresh() arriving after this starts a new
            // fetch instead of waiting on a task that has already finished.
            inFlight = nil
            isRefreshing = false
        }
        inFlight = task
        isRefreshing = true
        await task.value
    }

    private func fetchOnce() async {
        let started = generation
        do {
            let data = try await fetch()
            guard started == generation else { return } // signed out meanwhile
            let decoded = try TrainingState.decode(data)
            state = decoded
            lastError = nil
            try? FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        } catch {
            guard started == generation else { return }
            lastError = error.localizedDescription
        }
    }

    /// Sign-out or a different account: forget the state and delete the cached file.
    func clear() {
        generation += 1
        followUp = false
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
