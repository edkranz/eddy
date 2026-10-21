import Foundation
import SwiftData
import Testing
@testable import Eddy

/// `exclude_from_trends` on the phone (#41 - Exclude from trends): an excluded entry stays in the history list, weekly
/// stats and volume, and is left out of progress, PRs and the next session's baseline.
@MainActor
struct TrendExclusionTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    var store: HistoryStore { HistoryStore(context: context) }

    init() throws { container = try HistoryFixtures.container() }

    /// A bench session on 1 Sep (100 x 5), and a second on 8 Sep with an excluded 200 x 5 and a normal 105 x 5.
    private func seed() throws -> (first: Workout, second: Workout, excluded: WorkoutExercise) {
        HistoryFixtures.exercise("bench", name: "Bench", in: context)
        let first = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-01T22:00:00.000Z"), in: context)
        HistoryFixtures.set(HistoryFixtures.workoutExercise(first, exerciseId: "bench", in: context),
                            sort: 0, weightKg: 100, reps: 5, rir: 2, in: context)
        let second = HistoryFixtures.workout(start: try HistoryFixtures.date("2026-09-08T22:00:00.000Z"), in: context)
        let excluded = HistoryFixtures.workoutExercise(second, exerciseId: "bench", sort: 0, in: context)
        excluded.excludeFromTrends = true
        HistoryFixtures.set(excluded, sort: 0, weightKg: 200, reps: 5, rir: 2, in: context)
        let normal = HistoryFixtures.workoutExercise(second, exerciseId: "bench", sort: 1, in: context)
        HistoryFixtures.set(normal, sort: 0, weightKg: 105, reps: 5, rir: 2, in: context)
        return (first, second, excluded)
    }

    @Test func excludedEntryIsNotInProgressOrPRs() throws {
        let (_, second, _) = try seed()

        #expect(try store.progressSets(exerciseId: "bench").map(\.weightKg) == [100, 105])

        let state = try #require(try ExerciseProgressLoader.load(exerciseId: "bench", store: store))
        #expect(state.result.bestSets.compactMap(\.weightKg) == [100, 105])
        #expect(state.result.prs.allSatisfy { ($0.weightKg ?? 0) < 200 })

        let hits = try PRSummaryLoader.hits(workoutId: second.id, store: store)
        #expect(hits.contains { $0.label == "Heaviest weight: 105 kg" })
        #expect(!hits.contains { $0.label.contains("200") })
    }

    @Test func excludedEntryIsNotTheBaselineForLivePRsOrTheFinishRecap() throws {
        _ = try seed()
        // The finish recap counts ticked sets only.
        for set in try context.fetch(FetchDescriptor<WorkoutSet>()) { set.completedAt = .now }

        // PRTracker.baseline reads the history through this static, on its own background context.
        let baseline = try HistoryStore.progressSets(exerciseId: "bench", in: context)
        #expect(baseline.map(\.weightKg) == [100, 105])

        let best = try WorkoutSummary.previousBest(exerciseIds: ["bench"], excluding: UUID(), in: context)
        let expected = try #require(WorkoutSummary.e1rm(weightKg: 105, reps: 5, rir: 2))
        #expect(abs((best["bench"] ?? 0) - expected) < 0.001)
    }

    @Test func excludedEntryStillCountsInHistoryList() throws {
        let (_, second, excluded) = try seed()

        let detail = try #require(try WorkoutDetailLoader.load(workoutId: second.id, store: store))
        #expect(detail.blocks.count == 2)
        let block = try #require(detail.blocks.first { $0.id == excluded.id })
        #expect(block.excludeFromTrends)
        #expect(block.lines.count == 1)
        #expect(detail.blocks.filter(\.excludeFromTrends).count == 1)

        // Weekly sets and volume still count it.
        let calendar = EddyCalendar.calendar(timeZoneId: "UTC")
        let week = try store.statInputs(weekOf: second.startedAt, calendar: calendar)
        #expect(week.sets.count == 2)
    }

    @Test func togglingTheFlagMarksTheRowForSyncAndBack() throws {
        let (_, _, excluded) = try seed()
        excluded.excludeFromTrends = false
        excluded.needsSync = false
        let earlier = Date(timeIntervalSince1970: 1_000)
        excluded.updatedAt = earlier

        try WorkoutEditor.setExcludedFromTrends(true, for: excluded, in: context)
        #expect(excluded.excludeFromTrends)
        #expect(excluded.needsSync)
        #expect(excluded.updatedAt > earlier)
        #expect(excluded.toRow()["exclude_from_trends"] == .bool(true))

        excluded.needsSync = false
        try WorkoutEditor.setExcludedFromTrends(false, for: excluded, in: context)
        #expect(!excluded.excludeFromTrends)
        #expect(excluded.needsSync)
        #expect(excluded.toRow()["exclude_from_trends"] == .bool(false))
    }

    /// Workout detail's toggle looks the entry up in its workout; one deleted meanwhile (another device) is an error the
    /// screen shows, and nothing is marked for sync.
    @Test func theDetailToggleFindsTheEntryOrSaysItIsGone() throws {
        let (_, second, excluded) = try seed()
        excluded.needsSync = false
        #expect(throws: WorkoutEditError.entryGone) {
            try WorkoutEditor.setExcludedFromTrends(false, workoutExerciseId: UUID(), workoutId: second.id, in: context)
        }
        #expect(excluded.excludeFromTrends && !excluded.needsSync)
        try WorkoutEditor.setExcludedFromTrends(false, workoutExerciseId: excluded.id, workoutId: second.id, in: context)
        #expect(!excluded.excludeFromTrends && excluded.needsSync)
    }
}
