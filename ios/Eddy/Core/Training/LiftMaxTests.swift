import Foundation
import SwiftData

/// Spec §6 (#16 - Max test reminders): lifts the athlete opted into max-testing (exercise setting
/// `max_test_interval_days`) and whether the next test is due. The same rule as the engine's `maxTestsState`
/// (backend/src/engine/max-tests.ts), computed on the device from synced data: a test is due once `interval` local
/// calendar days have passed since the newest max-test set of the exercise, or there is none.
///
/// A max-test set is a completed, non-warm-up set marked `isMaxTest` that is not in the future. An exercise left out
/// of trends (`WorkoutExercise.excludeFromTrends`) is not a test (#41 - Exclude from trends). Sets and exercise rows
/// that are deleted are ignored. The engine reads 8 weeks of sets, the longest interval, so a test older than that
/// reads as "never tested", which is also due.
enum LiftMaxTests {
    /// How far back the views that watch max tests look. Longer than the longest interval (56 days): an older test
    /// can't change whether a lift is due, so the watched fetch stays small however long the history.
    static let watchWindowDays = 60

    /// Completed, live max-test sets from the last `watchWindowDays` before `now`: what Today's section and the
    /// notification lifecycle watch (each save refetches them). The due check itself (`due(in:)`) reads every test.
    static func watchedSets(now: Date) -> Predicate<WorkoutSet> {
        let since = now.addingTimeInterval(-Double(watchWindowDays) * 86_400)
        let never = Date.distantPast
        return #Predicate<WorkoutSet> { set in
            set.isMaxTest == true && set.deletedAt == nil && (set.completedAt ?? never) >= since
        }
    }

    /// The exercise ids that are due on the local day of `now`, sorted. `exercises` maps `sets` to their exercise
    /// (`WorkoutSet.workoutExerciseId`): pass the live rows of the workouts the sets belong to. `testsUntil`: only sets
    /// completed by then count (default `now`). A later `now` with `testsUntil` the real time answers "due by then"
    /// (the Saturday reminder).
    static func due(settings: [ExerciseSettings], sets: [WorkoutSet], now: Date, exercises: [WorkoutExercise],
                    timeZone: TimeZone = .current, testsUntil: Date? = nil) -> [String] {
        let cutoff = testsUntil ?? now
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let rows = Dictionary(exercises.filter { $0.deletedAt == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var newest: [String: Date] = [:]
        for set in sets where set.isMaxTest && set.deletedAt == nil && set.setType != .warmup {
            guard let at = set.completedAt, at <= cutoff,
                  let row = rows[set.workoutExerciseId], !row.excludeFromTrends else { continue }
            if let current = newest[row.exerciseId], current >= at { continue }
            newest[row.exerciseId] = at
        }
        let today = calendar.startOfDay(for: now)
        var out: Set<String> = []
        for row in settings where row.deletedAt == nil {
            guard let interval = row.maxTestIntervalDays else { continue }
            guard let tested = newest[row.exerciseId] else {
                out.insert(row.exerciseId)
                continue
            }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: tested), to: today).day ?? 0
            if days >= interval { out.insert(row.exerciseId) }
        }
        return out.sorted()
    }

    /// The lifts due now, read from the store: the opted-in exercises, their max-test sets, and those sets' live
    /// exercise rows in live workouts.
    @MainActor
    static func due(in context: ModelContext, now: Date = .now, timeZone: TimeZone = .current,
                    testsUntil: Date? = nil) -> [String] {
        let settings = (try? context.fetch(FetchDescriptor<ExerciseSettings>(
            predicate: #Predicate { $0.deletedAt == nil && $0.maxTestIntervalDays != nil }))) ?? []
        guard !settings.isEmpty else { return [] }
        let sets = (try? context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.isMaxTest == true && $0.deletedAt == nil && $0.completedAt != nil }))) ?? []
        let rowIds = Array(Set(sets.map(\.workoutExerciseId)))
        let rows = (try? context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.deletedAt == nil && rowIds.contains($0.id) }))) ?? []
        let workoutIds = Array(Set(rows.map(\.workoutId)))
        let liveWorkouts = Set(((try? context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.deletedAt == nil && workoutIds.contains($0.id) }))) ?? []).map(\.id))
        return due(settings: settings, sets: sets, now: now,
                   exercises: rows.filter { liveWorkouts.contains($0.workoutId) }, timeZone: timeZone,
                   testsUntil: testsUntil)
    }
}
