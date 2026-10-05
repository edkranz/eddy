import Foundation
import SwiftData
import Testing
@testable import Eddy

/// data/test-fixtures/exercise-search.json, shared with backend/test/exercise-search.test.ts.
private struct ExerciseSearchFixture: Decodable {
    struct Normalize: Decodable { let input: String; let expected: String }
    struct Case: Decodable { let query: String; let top: [String]; let history: [String: Int]? }
    let normalize: [Normalize]
    let cases: [Case]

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
}
