import Foundation
import Observation

/// Settings › Agent › Coach: the coach's records, fetched when the screen opens and on pull to refresh. Read-only.
@MainActor
@Observable
final class CoachModel {
    enum Phase: Equatable {
        case loading
        case loaded(CoachSnapshot)
        /// Nothing to show and the fetch failed (offline, say): the message says why.
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    @ObservationIgnored private let api: any CoachAPI

    init(api: any CoachAPI) {
        self.api = api
    }

    func load() async {
        do {
            phase = .loaded(try await api.coach())
        } catch {
            // A refresh that fails keeps what is already on screen.
            if case .loaded = phase { return }
            phase = .failed("Couldn't load your coach. \(APIError.message(for: error))")
        }
    }
}
