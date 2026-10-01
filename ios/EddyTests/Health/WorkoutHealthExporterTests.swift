import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct WorkoutHealthExporterTests {
    let since = Date(timeIntervalSince1970: 1_790_000_000)

    func candidate(_ id: String, source: String = "app", endOffset: TimeInterval? = 3_600, deleted: Bool = false,
                   categories: [String] = ["strength"]) -> WorkoutExportCandidate {
        WorkoutExportCandidate(
            id: UUID(uuidString: id)!, source: source, startedAt: since.addingTimeInterval(60),
            endedAt: endOffset.map { since.addingTimeInterval($0) }, deleted: deleted, workingSetCategories: categories
        )
    }

    @Test func classifiesByWorkingSetMajority() {
        #expect(WorkoutHealthExporter.classify([]) == .traditionalStrength)
        #expect(WorkoutHealthExporter.classify(["strength", "strength", "calisthenics"]) == .traditionalStrength)
        #expect(WorkoutHealthExporter.classify(["calisthenics", "calisthenics", "strength"]) == .functionalStrength)
        #expect(WorkoutHealthExporter.classify(["calisthenics", "strength"]) == .traditionalStrength)
        #expect(WorkoutHealthExporter.classify(["stretch", "mobility", "strength"]) == .flexibility)
    }

    @Test func pendingSkipsHevyImportsOldAndAlreadyExported() {
        let a = candidate("00000000-0000-7000-8000-00000000000A", categories: ["calisthenics", "calisthenics"])
        let list = [
            a,
            candidate("00000000-0000-7000-8000-00000000000B", source: "hevy_import"),
            candidate("00000000-0000-7000-8000-00000000000C", endOffset: -60),
            candidate("00000000-0000-7000-8000-00000000000D"),
            candidate("00000000-0000-7000-8000-00000000000E", endOffset: nil),
            candidate("00000000-0000-7000-8000-00000000000F", deleted: true),
        ]
        let pending = WorkoutHealthExporter.pending(list, exported: ["00000000-0000-7000-8000-00000000000d"], since: since)
        #expect(pending == [HealthWorkoutToSave(eddyWorkoutId: a.id, kind: .functionalStrength, start: a.startedAt, end: a.endedAt!)])
        #expect(WorkoutHealthExporter.pending(list, exported: [], since: nil).isEmpty)
    }

    @Test func exportPendingSavesOnceAndRemembers() async throws {
        let fake = FakeHealthService()
        let defaults = HealthTestSupport.defaults()
        defaults.set(since.timeIntervalSince1970, forKey: HealthDefaults.exportSince)
        let container = try HealthTestSupport.container()
        let a = candidate("00000000-0000-7000-8000-00000000000A")
        let exporter = WorkoutHealthExporter(service: fake, context: container.mainContext, defaults: defaults, candidates: { [a] })

        #expect(await exporter.exportPending() == 1)
        #expect(fake.saved.map(\.eddyWorkoutId) == [a.id])
        #expect(await exporter.exportPending() == 0)
        #expect(fake.saved.count == 1)
    }

    @Test func exportPendingRemembersNothingWhenHealthRefuses() async throws {
        struct Denied: Error {}
        let fake = FakeHealthService()
        fake.saveError = Denied()
        let defaults = HealthTestSupport.defaults()
        defaults.set(since.timeIntervalSince1970, forKey: HealthDefaults.exportSince)
        let container = try HealthTestSupport.container()
        let exporter = WorkoutHealthExporter(
            service: fake, context: container.mainContext, defaults: defaults,
            candidates: { [self.candidate("00000000-0000-7000-8000-00000000000A")] }
        )
        #expect(await exporter.exportPending() == 0)
        #expect(defaults.stringArray(forKey: HealthDefaults.exportedWorkoutIds) ?? [] == [])
    }

    @Test func candidatesCountWorkingSetsByExerciseCategory() throws {
        let context = try makeContext()
        context.insert(Exercise(id: "pull-up", name: "Pull-up", category: .calisthenics, trackingType: .bodyweightReps))
        context.insert(Exercise(id: "bench", name: "Bench", category: .strength))
        let workout = Workout(name: "Pull", startedAt: since.addingTimeInterval(60), endedAt: since.addingTimeInterval(3_600))
        context.insert(workout)
        let pull = WorkoutExercise(workoutId: workout.id, exerciseId: "pull-up", sort: 0)
        let bench = WorkoutExercise(workoutId: workout.id, exerciseId: "bench", sort: 1)
        context.insert(pull)
        context.insert(bench)
        context.insert(WorkoutSet(workoutExerciseId: pull.id, sort: 0, type: .warmup))
        for i in 1...3 { context.insert(WorkoutSet(workoutExerciseId: pull.id, sort: i)) }
        context.insert(WorkoutSet(workoutExerciseId: bench.id, sort: 0))
        let hevy = Workout(name: "Old", startedAt: since.addingTimeInterval(60), endedAt: since.addingTimeInterval(600), source: "hevy_import")
        context.insert(hevy)
        try context.save()

        let list = try WorkoutHealthExporter.candidates(in: context, since: since)
        #expect(list.map(\.id) == [workout.id])
        #expect(list.first?.workingSetCategories.sorted() == ["calisthenics", "calisthenics", "calisthenics", "strength"])
        #expect(WorkoutHealthExporter.classify(list[0].workingSetCategories) == .functionalStrength)
        #expect(try WorkoutHealthExporter.candidates(in: context, since: nil).isEmpty)
    }

    @Test func finishingALiveWorkoutPostsTheFinishNotification() async throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench"))
        try context.save()
        let session = try WorkoutSession.startEmpty(in: context)
        let bench = try session.addExercise("bench", restS: 120)
        try session.addSet(to: bench)
        let set = try #require(session.sets(for: bench).first)
        try session.update(set) { $0.weightKg = 60; $0.reps = 5 }
        try session.complete(set)

        let received = FinishRecorder()
        let token = NotificationCenter.default.addObserver(forName: .eddyWorkoutFinished, object: nil, queue: nil) { note in
            received.ids.append(note.userInfo?["workout_id"] as? UUID)
        }
        defer { NotificationCenter.default.removeObserver(token) }
        _ = try session.finish()
        #expect(received.ids == [session.workout.id])
        #expect(session.workout.endedAt != nil)
    }
}

/// Collects notification payloads (delivered synchronously on the posting thread).
private final class FinishRecorder: @unchecked Sendable {
    var ids: [UUID?] = []
}
