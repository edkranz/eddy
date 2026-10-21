import SwiftData
import SwiftUI

/// Spec §6 (#16 - Max test reminders): "Max test due ›" for a lift the athlete opted into once its last max test is
/// older than its interval (or it has none). Same look as the GTG row (`GTGMaxTestDueRow`); tapping it opens the
/// exercise page, where the reminder is set and the progress shows.
struct MaxTestDueRow: View {
    let exerciseId: String
    let exerciseName: String
    let intervalDays: Int

    var body: some View {
        EddyRow("Max test due", subtitle: "Test your \(exerciseName) max: every \(intervalDays) days")
    }

    static func identifier(_ exerciseId: String) -> String { "maxTestDue-\(exerciseId)" }
}

/// Today's "Max tests" section, under the plan card: one row per due lift, nothing when none is due. It reads its own
/// data, so a set logged elsewhere in the app moves it without redrawing Today.
struct MaxTestDueSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil && $0.maxTestIntervalDays != nil })
    private var optedIn: [ExerciseSettings]
    /// The recent completed max tests (`LiftMaxTests.watchedSets`): a narrow fetch, as every save refetches it.
    @Query private var testSets: [WorkoutSet]
    /// Entries left out of trends: a max test there stops counting.
    @Query(filter: #Predicate<WorkoutExercise> { $0.excludeFromTrends == true && $0.deletedAt == nil })
    private var excluded: [WorkoutExercise]
    @State private var due: [Item] = []

    init() {
        _testSets = Query(filter: LiftMaxTests.watchedSets(now: .now))
    }

    struct Item: Identifiable, Equatable {
        let exerciseId: String
        let name: String
        let intervalDays: Int
        let exercise: Exercise
        var id: String { exerciseId }
        static func == (a: Item, b: Item) -> Bool {
            a.exerciseId == b.exerciseId && a.name == b.name && a.intervalDays == b.intervalDays
        }
    }

    /// What the due list depends on; it is recomputed when this changes (or the day rolls over).
    struct Key: Equatable {
        var settings: [String]
        var sets: [String]
        var day: String
    }

    /// The opted-in lifts, their tests (as the notification lifecycle's `maxTestSignature` reads them, with the entries
    /// left out of trends) and the local day.
    static func refreshKey(settings: [ExerciseSettings], sets: [WorkoutSet], excluded: [WorkoutExercise], day: String) -> Key {
        Key(settings: settings.map { "\($0.id)|\($0.maxTestIntervalDays ?? 0)|\($0.updatedAt.timeIntervalSince1970)" },
            sets: NotificationLifecycleModifier.maxTestSignature(sets: sets, excluded: excluded),
            day: day)
    }

    private var key: Key {
        Self.refreshKey(settings: optedIn, sets: testSets, excluded: excluded, day: DayKey.string(.now, timeZone: app.timeZone))
    }

    var body: some View {
        // A stack, not a `Group`: a modifier on an empty group never runs, and the task is what fills the list.
        VStack(alignment: .leading, spacing: 0) {
            if !due.isEmpty {
                EddySection("Max tests") {
                    EddyRowStack {
                        ForEach(due) { item in
                            NavigationLink {
                                ExerciseDetailView(exercise: item.exercise)
                            } label: {
                                MaxTestDueRow(exerciseId: item.exerciseId, exerciseName: item.name, intervalDays: item.intervalDays)
                            }
                            .buttonStyle(.eddyLink())
                            .accessibilityIdentifier(MaxTestDueRow.identifier(item.exerciseId))
                        }
                    }
                }
            }
        }
        .task(id: key) { due = load() }
    }

    private func load() -> [Item] {
        let ids = LiftMaxTests.due(in: context, now: .now, timeZone: app.timeZone)
        guard !ids.isEmpty else { return [] }
        let names = Exercise.names(for: ids, in: context)
        let intervals = Dictionary(optedIn.compactMap { row in row.maxTestIntervalDays.map { (row.exerciseId, $0) } },
                                   uniquingKeysWith: { first, _ in first })
        // A due lift whose exercise isn't in the library (not synced yet) has no page to open: no row.
        return ids.compactMap { id in
            ((try? Exercise.find(id: id, in: context)) ?? nil).map {
                Item(exerciseId: id, name: names[id] ?? id, intervalDays: intervals[id] ?? 0, exercise: $0)
            }
        }
    }
}
