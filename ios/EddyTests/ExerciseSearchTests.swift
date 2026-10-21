import Foundation
import SwiftData
import Testing
@testable import Eddy

/// data/test-fixtures/exercise-search.json, shared with backend/test/exercise-search.test.ts.
private struct ExerciseSearchFixture: Decodable {
    struct Normalize: Decodable { let input: String; let expected: String }
    struct Case: Decodable { let query: String; let top: [String]; let history: [String: Int]? }
    /// Results must start with `top`; `preferences` is exercise id → "avoid" | "prefer"; `absent` ids are left out
    /// unless avoided exercises are asked for.
    struct PreferenceCase: Decodable {
        let query: String
        let preferences: [String: String]
        let history: [String: Int]?
        let top: [String]
        let absent: [String]?
    }
    let normalize: [Normalize]
    let cases: [Case]
    let preferenceCases: [PreferenceCase]

    static func load() throws -> ExerciseSearchFixture {
        let url = RepoFixtures.repoRoot.appending(path: "data/test-fixtures/exercise-search.json")
        return try JSONDecoder().decode(ExerciseSearchFixture.self, from: Data(contentsOf: url))
    }
}

/// The bundled reference exercises, as search candidates.
private func referenceCandidates() throws -> [ExerciseSearch.Candidate] {
    struct Ref: Decodable { let exercises: [Row] }
    struct Row: Decodable { let id: String; let name: String; let aliases: [String]; let level: String? }
    let url = try #require(Bundle.main.url(forResource: "reference", withExtension: "json"))
    return try JSONDecoder().decode(Ref.self, from: Data(contentsOf: url)).exercises
        .map { ExerciseSearch.Candidate(id: $0.id, name: $0.name, aliases: $0.aliases, level: $0.level) }
}

struct ExerciseSearchFixtureTests {
    @Test func normalisesLikeTheBackend() throws {
        for c in try ExerciseSearchFixture.load().normalize {
            #expect(ExerciseSearch.normalize(c.input) == c.expected, "\(c.input)")
        }
    }

    @Test func ranksTheReferenceCatalogLikeTheBackend() throws {
        let catalog = try referenceCandidates()
        let fixture = try ExerciseSearchFixture.load()
        #expect(fixture.cases.count >= 30)
        for c in fixture.cases {
            let ids = ExerciseSearch.rank(c.query, catalog, history: c.history ?? [:]).map(\.item.id)
            #expect(Array(ids.prefix(c.top.count)) == c.top, "\(c.query)")
        }
    }
}

extension ExerciseSearchFixtureTests {
    @Test func ranksPreferencesLikeTheBackend() throws {
        let catalog = try referenceCandidates()
        let fixture = try ExerciseSearchFixture.load()
        #expect(!fixture.preferenceCases.isEmpty)
        for c in fixture.preferenceCases {
            let preferences = c.preferences.compactMapValues(ExercisePreference.init(rawValue:))
            #expect(preferences.count == c.preferences.count, "\(c.query): unknown preference")
            let ids = ExerciseSearch.rank(c.query, catalog, history: c.history ?? [:], preferences: preferences).map(\.item.id)
            #expect(Array(ids.prefix(c.top.count)) == c.top, "\(c.query) \(c.preferences)")
            for id in c.absent ?? [] { #expect(!ids.contains(id), "\(c.query): \(id) should be left out") }
            let withAvoided = ExerciseSearch.rank(c.query, catalog, history: c.history ?? [:], preferences: preferences,
                                                  includeAvoided: true).map(\.item.id)
            for id in c.absent ?? [] { #expect(withAvoided.contains(id), "\(c.query): \(id) should return with includeAvoided") }
        }
    }
}

struct ExerciseSearchRankingTests {
    let lib: [ExerciseSearch.Candidate] = [
        .init(id: "push-up-wide", name: "Push-Up Wide", aliases: [], level: "beginner"),
        .init(id: "pushups", name: "Pushups", aliases: ["Push Up"], level: "beginner"),
        .init(id: "clock-push-up", name: "Clock Push-Up", aliases: [], level: "intermediate"),
        .init(id: "decline-push-up", name: "Decline Push-Up", aliases: [], level: "beginner"),
        .init(id: "ring-row", name: "Ring Row", aliases: ["Australian Pull Up"], level: "beginner"),
        .init(id: "pullups", name: "Pullups", aliases: [], level: "beginner"),
    ]

    @Test func tiersRunExactPrefixWordsWordPrefixFuzzyAlias() {
        #expect(ExerciseSearch.rank("push up", lib).map { "\($0.item.id):\($0.tier)" }
            == ["pushups:0", "push-up-wide:1", "decline-push-up:2", "clock-push-up:2"])
        #expect(ExerciseSearch.rank("pus", lib).map(\.tier) == [1, 1, 3, 3])
        #expect(ExerciseSearch.rank("pushpu", lib).first?.tier == 4)
        #expect(ExerciseSearch.rank("australian", lib).map { "\($0.item.id):\($0.tier)" } == ["ring-row:5"])
    }

    @Test func loggedExercisesMoveUpATierAndLeadIt() {
        #expect(ExerciseSearch.rank("push up", lib, history: ["decline-push-up": 1]).map(\.item.id)
            == ["pushups", "decline-push-up", "push-up-wide", "clock-push-up"])
    }

    @Test func avoidedExercisesAreLeftOutUnlessIncluded() {
        let avoided: [String: ExercisePreference] = ["pushups": .avoid]
        #expect(ExerciseSearch.rank("push up", lib, preferences: avoided).map(\.item.id)
            == ["push-up-wide", "decline-push-up", "clock-push-up"])
        #expect(ExerciseSearch.rank("push up", lib, preferences: avoided, includeAvoided: true).map(\.item.id)
            == ["pushups", "push-up-wide", "decline-push-up", "clock-push-up"])
    }

    @Test func preferredLeadTheirTierBeforeTimesLogged() {
        // Within tier 2, decline (logged once, so moved up a tier) is not displaced; clock is preferred and leads its tier.
        let preferred: [String: ExercisePreference] = ["clock-push-up": .prefer]
        #expect(ExerciseSearch.rank("push up", lib, preferences: preferred).map(\.item.id)
            == ["pushups", "push-up-wide", "clock-push-up", "decline-push-up"])
        // Logging adds a tier but never outranks a preference inside the same tier.
        #expect(ExerciseSearch.rank("push up", lib, history: ["decline-push-up": 5], preferences: ["push-up-wide": .prefer])
            .map(\.item.id) == ["pushups", "push-up-wide", "decline-push-up", "clock-push-up"])
    }

    @Test func aPreferenceNeverOutranksABetterMatch() {
        let ranked = ExerciseSearch.rank("push up", lib, preferences: ["clock-push-up": .prefer])
        #expect(ranked.first?.item.id == "pushups")
        #expect(ranked.map(\.tier) == [0, 1, 2, 2])
    }

    @Test func blankQueryMatchesNothing() {
        #expect(ExerciseSearch.rank("  -- ", lib).isEmpty)
    }
}

@MainActor
struct ExerciseSearchHistoryTests {
    @Test func countsLiveLoggedExercises() throws {
        let context = try makeContext()
        let workout = Workout(name: "W")
        context.insert(workout)
        context.insert(WorkoutExercise(workoutId: workout.id, exerciseId: "pushups", sort: 0))
        context.insert(WorkoutExercise(workoutId: workout.id, exerciseId: "pushups", sort: 1))
        let gone = WorkoutExercise(workoutId: workout.id, exerciseId: "pullups", sort: 2)
        gone.deletedAt = .now
        context.insert(gone)
        try context.save()
        #expect(ExerciseFilter.historyCounts(in: context) == ["pushups": 2])
    }

    @Test func libraryFilterBoostsHistory() {
        let list = [
            Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db", aliases: ["Push Up"]),
            Exercise(id: "push-up-wide", name: "Push-Up Wide", source: "free-exercise-db"),
            Exercise(id: "diamond-push-up", name: "Diamond Push-Up", source: "curated"),
        ]
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "push up"), to: list).map(\.id) == ["pushups", "push-up-wide", "diamond-push-up"])
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "push up"), to: list, history: ["diamond-push-up": 3]).map(\.id)
            == ["pushups", "diamond-push-up", "push-up-wide"])
    }

    @Test func aPickerLeavesAvoidedExercisesOutAndTheLibraryKeepsThem() {
        let list = [
            Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db", aliases: ["Push Up"]),
            Exercise(id: "push-up-wide", name: "Push-Up Wide", source: "free-exercise-db"),
        ]
        let avoided: [String: ExercisePreference] = ["push-up-wide": .avoid]
        for query in [ExerciseQuery(), ExerciseQuery(text: "push up")] {
            #expect(ExerciseFilter.apply(query, to: list, preferences: avoided, includeAvoided: false).map(\.id) == ["pushups"])
            #expect(Set(ExerciseFilter.apply(query, to: list, preferences: avoided, includeAvoided: true).map(\.id))
                == ["pushups", "push-up-wide"])
        }
        // Preferred ones are never dropped.
        #expect(ExerciseFilter.apply(ExerciseQuery(), to: list, preferences: ["push-up-wide": .prefer], includeAvoided: false).count == 2)
    }

    @Test func theHevyMappingPickerKeepsAvoidedExercisesWhileWorkoutPickersDropThem() {
        // Library: not a picker. Workout picker: a picker. Hevy mapping: a picker that asked to include them.
        #expect(ExerciseListContent.listsAvoided(picking: false, includesAvoided: false))
        #expect(!ExerciseListContent.listsAvoided(picking: true, includesAvoided: false))
        #expect(ExerciseListContent.listsAvoided(picking: true, includesAvoided: true))
        let list = [Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db"),
                    Exercise(id: "push-up-wide", name: "Push-Up Wide", source: "free-exercise-db")]
        let avoided: [String: ExercisePreference] = ["push-up-wide": .avoid]
        for text in ["", "push up"] {
            let shown = ExerciseFilter.apply(ExerciseQuery(text: text), to: list, preferences: avoided,
                                             includeAvoided: ExerciseListContent.listsAvoided(picking: true, includesAvoided: true))
            #expect(shown.map(\.id).contains("push-up-wide"), "\(text)")
        }
    }

    @Test func libraryKeepsAvoidedExercisesVisibleAndRanksPreferredFirst() {
        let list = [
            Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db", aliases: ["Push Up"]),
            Exercise(id: "push-up-wide", name: "Push-Up Wide", source: "free-exercise-db"),
            Exercise(id: "push-up-close", name: "Push-Up Close", source: "free-exercise-db"),
        ]
        let preferences: [String: ExercisePreference] = ["pushups": .avoid, "push-up-close": .prefer]
        // The athlete's own library shows an avoided exercise (with its marker) so it can be found and changed; the
        // preferred one leads the tier it is in (both of the others start with the query).
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "push up"), to: list, preferences: preferences).map(\.id)
            == ["pushups", "push-up-close", "push-up-wide"])
        // No search text: alphabetical, nothing hidden.
        #expect(ExerciseFilter.apply(ExerciseQuery(), to: list, preferences: preferences).map(\.id).count == 3)
    }
}
