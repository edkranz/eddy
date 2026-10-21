import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ExerciseFilterTests {
    func sample() -> [Exercise] {
        [
            Exercise(id: "bench", name: "Barbell Bench Press", source: "free-exercise-db", equipment: ["barbell"],
                     muscles: [.init(muscleId: "chest", role: .primary), .init(muscleId: "triceps", role: .secondary)],
                     aliases: ["bench press (barbell)"]),
            Exercise(id: "db-bench", name: "Dumbbell Bench Press", source: "free-exercise-db", equipment: ["dumbbell", "bench"],
                     muscles: [.init(muscleId: "chest", role: .primary)]),
            Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db", category: .calisthenics,
                     trackingType: .bodyweightReps, muscles: [.init(muscleId: "chest", role: .primary)], aliases: ["push-up"]),
            Exercise(id: "squat", name: "Barbell Squat", source: "free-exercise-db", equipment: ["barbell"],
                     muscles: [.init(muscleId: "quads", role: .primary)]),
            Exercise(id: "pike", name: "Pike Stretch", source: "curated", category: .stretch, trackingType: .hold,
                     muscles: [.init(muscleId: "hamstrings", role: .primary)]),
        ]
    }

    // MARK: perf M4

    /// The snapshot path the library screen ranks off the main actor gives what `apply` gives.
    @Test func candidateResultsMatchApply() {
        let candidates = ExerciseFilter.candidates(sample())
        #expect(candidates.map(\.id) == ["bench", "squat", "db-bench", "pike", "pushups"])
        let queries = [ExerciseQuery(), ExerciseQuery(text: "bench"), ExerciseQuery(text: "push up"),
                       ExerciseQuery(text: "benhc"), ExerciseQuery(muscle: "chest"), ExerciseQuery(text: "press", equipment: "barbell"),
                       ExerciseQuery(category: .stretch), ExerciseQuery(equipment: EquipmentCatalog.bodyweightFilter)]
        for q in queries {
            #expect(ExerciseFilter.results(q, in: candidates, history: ["db-bench": 2])
                    == ExerciseFilter.apply(q, to: sample(), history: ["db-bench": 2]).map(\.id))
        }
    }

    /// The three-row edit distance equals the full-matrix optimal string alignment distance.
    @Test func editDistanceMatchesTheFullMatrix() {
        func reference(_ a: String, _ b: String) -> Int {
            let a = Array(a.utf8), b = Array(b.utf8)
            if a.isEmpty { return b.count }
            if b.isEmpty { return a.count }
            var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
            for i in 0...a.count { d[i][0] = i }
            for j in 0...b.count { d[0][j] = j }
            for i in 1...a.count {
                for j in 1...b.count {
                    let cost = a[i - 1] == b[j - 1] ? 0 : 1
                    var v = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                    if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] { v = min(v, d[i - 2][j - 2] + 1) }
                    d[i][j] = v
                }
            }
            return d[a.count][b.count]
        }
        let words = ["", "a", "ab", "ba", "bench", "bnech", "benhc", "press", "pres", "deadlift", "dedalift", "squat",
                     "sqaut", "pullup", "pulldown", "ca", "abc", "acb", "bca"]
        for a in words {
            for b in words { #expect(ExerciseSearch.editDistance(a, b) == reference(a, b), "\(a) / \(b)") }
        }
    }

    @Test func emptyQueryReturnsAllAlphabetically() {
        #expect(ExerciseFilter.apply(ExerciseQuery(), to: sample()).map(\.id) == ["bench", "squat", "db-bench", "pike", "pushups"])
    }

    @Test func allTokensMustMatchNameOrAlias() {
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "bench bar"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "push up"), to: sample()).map(\.id) == ["pushups"])
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "BÉNCH"), to: sample()).count == 2)
    }

    @Test func prefixMatchesRankFirst() {
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "dumbbell"), to: sample()).first?.id == "db-bench")
    }

    @Test func filtersByMuscleEquipmentCategory() {
        #expect(ExerciseFilter.apply(ExerciseQuery(muscle: "triceps"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(muscle: "chest", equipment: "barbell"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(category: .stretch), to: sample()).map(\.id) == ["pike"])
        #expect(ExerciseFilter.apply(ExerciseQuery(equipment: "bench"), to: sample()).map(\.id) == ["db-bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(equipment: EquipmentCatalog.bodyweightFilter), to: sample()).map(\.id) == ["pike", "pushups"])
    }

    @Test func hidesDeleted() {
        let list = sample()
        list[0].deletedAt = .now
        #expect(!ExerciseFilter.apply(ExerciseQuery(), to: list).contains { $0.id == "bench" })
    }
}

@MainActor
struct ExerciseDraftTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func validation() {
        var d = ExerciseDraft()
        #expect(d.validationMessage == "Enter a name.")
        d.name = "Ring Row"
        #expect(d.validationMessage == "Pick at least one primary muscle.")
        d.roles["lats"] = .secondary
        #expect(d.validationMessage != nil)
        d.roles["upper_back"] = .primary
        #expect(d.validationMessage == nil)
        #expect(d.muscles.map(\.muscleId) == ["upper_back", "lats"])
    }

    @Test func savesNewCustomExerciseMarkedForSync() throws {
        let context = try makeContext()
        var d = ExerciseDraft(name: "  Ring Row ")
        d.category = .calisthenics
        d.equipment = ["rings"]
        d.trackingType = .bodyweightReps
        d.roles = ["upper_back": .primary, "biceps": .secondary]
        d.instructions = "Hang under rings\n\n  Row chest to rings  "
        let e = try d.save(into: nil, userId: userId, in: context, now: t0)
        #expect(e.name == "Ring Row")
        #expect(e.userId == userId.wireString)
        #expect(e.isCustom)
        #expect(e.source == "custom")
        #expect(e.needsSync)
        #expect(e.bwFactor == 1.0)
        #expect(e.instructions == ["Hang under rings", "Row chest to rings"])
        #expect(e.equipment == ["rings"])
        #expect(Array(e.id)[14] == "7")
        #expect(try Exercise.fetchDirty(in: context).map(\.id) == [e.id])
    }

    @Test func alternativeEquipmentSetsRoundTripThroughTheDraft() throws {
        let context = try makeContext()
        var d = ExerciseDraft(name: "Calf Raise")
        d.roles = ["calves": .primary]
        d.equipment = ["machine"]
        d.alternatives = [["dumbbell", "box"], ["box"], [], ["box"], ["machine"]]
        let e = try d.save(into: nil, userId: userId, in: context, now: t0)
        // Sorted inside each set; a repeat or the main set is dropped; an empty set means bodyweight.
        #expect(e.equipmentAlternatives == [["box", "dumbbell"], ["box"], []])
        #expect(e.needsSync)
        #expect(ExerciseDraft(exercise: e).alternatives == [["box", "dumbbell"], ["box"], []])
        var edit = ExerciseDraft(exercise: e)
        edit.alternatives.removeAll()
        try edit.save(into: e, userId: userId, in: context, now: t0.addingTimeInterval(5))
        #expect(e.equipmentAlternatives.isEmpty)
    }

    @Test func alternativeSetsDescribeThemselves() {
        #expect(ExerciseDraft.describe(alternative: ["dumbbell", "box"]) == "Box or step, Dumbbell")
        #expect(ExerciseDraft.describe(alternative: []) == "Bodyweight")
    }

    @Test func editsExistingExercise() throws {
        let context = try makeContext()
        var d = ExerciseDraft(name: "Ring Row")
        d.roles = ["upper_back": .primary]
        let e = try d.save(into: nil, userId: userId, in: context, now: t0)
        var edit = ExerciseDraft(exercise: e)
        edit.trackingType = .hold
        try edit.save(into: e, userId: userId, in: context, now: t0.addingTimeInterval(10))
        #expect(e.tracking == .hold)
        #expect(e.updatedAt == t0.addingTimeInterval(10))
        #expect(try context.fetch(FetchDescriptor<Exercise>()).count == 1)
    }
}
