import SwiftData
import SwiftUI

/// The live exercises as search values (`ExerciseFilter.Candidate`) and the rows by id, built once per library change:
/// a keystroke then reads no model properties, and the ranking can run off the main actor. Shared by the exercise
/// library (and its pickers) and the live workout's swap sheet.
struct ExerciseLibrarySnapshot {
    var candidates: [ExerciseFilter.Candidate] = []
    var byId: [String: Exercise] = [:]
    /// Bumped on every rebuild, so a ranking of the previous library runs again.
    var generation = 0

    static func make(_ exercises: [Exercise], generation: Int = 0) -> ExerciseLibrarySnapshot {
        ExerciseLibrarySnapshot(candidates: ExerciseFilter.candidates(exercises),
                                byId: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                                generation: generation)
    }

    /// Before the index's first build (one render), built from the screen's rows for that render.
    func orBuilt(from exercises: [Exercise]) -> ExerciseLibrarySnapshot {
        candidates.isEmpty && !exercises.isEmpty ? Self.make(exercises) : self
    }
}

/// Keeps `library` in step with the live exercises: a zero-size view with its own query. Noticing an edit means reading
/// every row's `updatedAt` (~1,000); here that happens when the rows change, not on every redraw of the screen around it
/// (each keystroke in its search field).
struct ExerciseLibraryIndex: View {
    @Binding var library: ExerciseLibrarySnapshot
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name)
    private var exercises: [Exercise]

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: Self.version(exercises)) {
                library = ExerciseLibrarySnapshot.make(exercises, generation: library.generation + 1)
            }
    }

    /// Changes when a row is added, removed or edited (a reference refresh, a custom exercise).
    static func version(_ exercises: [Exercise]) -> [Date] {
        [Date(timeIntervalSince1970: Double(exercises.count)), exercises.lazy.map(\.updatedAt).max() ?? .distantPast]
    }
}

/// Search text ranking for the library screens: after a short pause in typing, off the main actor.
enum ExerciseRanking {
    /// Pause after a keystroke before ranking ~1,000 exercises.
    static let debounce: Duration = .milliseconds(150)

    /// What a ranking depends on (the `.task(id:)` that runs it).
    struct Key: Equatable {
        let query: ExerciseQuery
        let generation: Int
        let historyCount: Int
        /// Avoid / prefer markers: a change re-ranks the search.
        var preferences: [String: ExercisePreference] = [:]
    }

    /// The ids matching `query`, ranked, or nil when there is no search text or a newer keystroke cancelled this one.
    static func rank(_ query: ExerciseQuery, in candidates: [ExerciseFilter.Candidate],
                     history: [String: Int], preferences: [String: ExercisePreference] = [:],
                     includeAvoided: Bool = true) async -> [String]? {
        guard !ExerciseSearch.tokens(query.text).isEmpty else { return nil }
        try? await Task.sleep(for: debounce)
        guard !Task.isCancelled else { return nil }
        let ids = await Task.detached(priority: .userInitiated) {
            ExerciseFilter.results(query, in: candidates, history: history, preferences: preferences,
                                   includeAvoided: includeAvoided)
        }.value
        return Task.isCancelled ? nil : ids
    }
}
