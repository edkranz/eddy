import Foundation
import Observation

/// One stored night of recovery: the muscle states the engine computed at `at` (GET /v1/training-state/history).
struct RecoverySnapshot: Equatable, Sendable, Identifiable {
    var at: Date
    var muscles: [TrainingState.MuscleState]
    var id: Date { at }

    /// The muscles keyed by id, the shape the Recovery screen reads for live state.
    var musclesById: [String: TrainingState.MuscleState] {
        Dictionary(muscles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    var recoveryById: [String: Double] {
        Dictionary(muscles.map { ($0.id, $0.recoveryPct) }, uniquingKeysWith: { a, _ in a })
    }

    private struct Wire: Decodable { var snapshots: [Row] }
    private struct Row: Decodable {
        var at: Date
        var muscles: [TrainingState.MuscleState]
    }

    /// Decodes the history response, newest first as the server sends it.
    static func decodeHistory(_ data: Data) throws -> [RecoverySnapshot] {
        try TrainingState.makeDecoder().decode(Wire.self, from: data).snapshots.map {
            RecoverySnapshot(at: $0.at, muscles: $0.muscles)
        }
    }

    /// "Mon 21 Dec" for the strip of past nights.
    func chipTitle(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        at.eddyWeekdayDate(in: timeZone, locale: locale)
    }

    /// The banner over a past night: "As it was Mon 21 Dec, 3:00 am".
    func bannerText(in timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> String {
        "As it was " + at.eddyWeekdayDateTime(in: timeZone, locale: locale)
    }

    /// One snapshot per local day (the latest of each), newest first, so two runs on a day show one chip.
    static func onePerDay(_ snapshots: [RecoverySnapshot], timeZone: TimeZone) -> [RecoverySnapshot] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var seen = Set<DateComponents>()
        var out: [RecoverySnapshot] = []
        for s in snapshots.sorted(by: { $0.at > $1.at }) {
            let day = calendar.dateComponents([.year, .month, .day], from: s.at)
            if seen.insert(day).inserted { out.append(s) }
        }
        return out
    }
}

/// Loads the stored nightly snapshots for the Recovery screen's "back in time" strip. Failures leave the list as it
/// was (empty at first), so the strip simply does not show offline.
@MainActor
@Observable
final class RecoveryHistoryStore {
    nonisolated static let limit = 60

    private(set) var snapshots: [RecoverySnapshot] = []
    private(set) var isLoading = false

    @ObservationIgnored private let fetch: @Sendable () async throws -> Data

    init(fetch: @escaping @Sendable () async throws -> Data) {
        self.fetch = fetch
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let data = try? await fetch(), let decoded = try? RecoverySnapshot.decodeHistory(data) else { return }
        snapshots = decoded
    }
}
