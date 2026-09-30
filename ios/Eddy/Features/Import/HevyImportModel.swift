import Foundation
import Observation

/// Drives the Hevy CSV import: preview → map unmatched names → commit → sync.
@MainActor
@Observable
final class HevyImportModel {
    enum Phase: Equatable {
        case idle
        case uploading
        case preview(HevyPreview)
        case committing
        case done(HevyCommitResult)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// hevy_name → exercise_id chosen by the user (pre-filled with the best suggestion).
    var mappings: [String: String] = [:]
    private let api: any HevyImportAPI
    private let sync: () async throws -> Void

    /// - Parameter sync: runs a full sync. Called before commit (so custom exercises created
    ///   during mapping exist on the server) and after commit (to pull the imported workouts).
    init(api: any HevyImportAPI, sync: @escaping () async throws -> Void) {
        self.api = api
        self.sync = sync
    }

    var preview: HevyPreview? {
        if case .preview(let p) = phase { return p }
        return nil
    }

    var unmappedNames: [String] {
        (preview?.unmatched ?? []).map(\.hevyName).filter { mappings[$0] == nil }
    }

    var canCommit: Bool { preview != nil && unmappedNames.isEmpty }

    func loadPreview(csv: Data) async {
        phase = .uploading
        do {
            let p = try await api.hevyPreview(csv: csv)
            mappings = [:]
            for u in p.unmatched {
                if let best = u.suggestions.max(by: { $0.score < $1.score }) { mappings[u.hevyName] = best.exerciseId }
            }
            phase = .preview(p)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func map(_ hevyName: String, to exerciseId: String?) {
        mappings[hevyName] = exerciseId
    }

    func commit() async {
        guard let p = preview, canCommit else { return }
        phase = .committing
        do {
            try await sync()
            let names = Set(p.unmatched.map(\.hevyName))
            let result = try await api.hevyCommit(HevyCommitBody(importId: p.importId,
                                                                 mappings: mappings.filter { names.contains($0.key) }))
            try await sync()
            phase = .done(result)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func reset() {
        phase = .idle
        mappings = [:]
    }

    private static func message(_ error: Error) -> String {
        switch error as? APIError {
        case .server(_, _, let message): message
        case .transport: "You're offline. Connect to the internet to import."
        case .unauthorized: "Please sign in again."
        default: String(describing: error)
        }
    }
}
