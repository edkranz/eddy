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
    private(set) var checkInError: String?
    @ObservationIgnored private let api: any CoachAPI

    init(api: any CoachAPI) {
        self.api = api
    }

    /// Answers "how is it going?" for a limitation, then reloads. A failure leaves the question on screen.
    func checkIn(_ limitation: CoachLimitation, status: String) async {
        do {
            try await api.checkIn(limitationId: limitation.id, status: status)
            await load()
        } catch {
            checkInError = "Couldn't save that. \(APIError.message(for: error))"
        }
    }

    func load() async {
        checkInError = nil
        do {
            phase = .loaded(try await api.coach())
        } catch {
            // A refresh that fails keeps what is already on screen.
            if case .loaded = phase { return }
            phase = .failed("Couldn't load your coach. \(APIError.message(for: error))")
        }
    }
}
