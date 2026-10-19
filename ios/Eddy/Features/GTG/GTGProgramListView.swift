import SwiftData
import SwiftUI

/// Train → GTG: today's next prompt (none once today's GTG is done: never a later day's, `GTGStats.today`), then
/// every program with its schedule, today's sets and reps and an active toggle.
/// Tap for the program's detail; swipe or long-press to test a max, edit or delete. Train's "+" adds one.
struct GTGProgramListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<GTGProgram> { $0.deletedAt == nil }, sort: \GTGProgram.createdAt) private var programs: [GTGProgram]
    @Query private var recent: [GTGSet]
    @Query private var settings: [UserSettings]
    @State private var editing: GTGProgram?
    @State private var testingMax: GTGProgram?

    init() {
        let since = QueryWindow.since(daysBefore: 2)   // ≥ 36 h, and the same query on every Train redraw
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil })
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        let snapshots = recent.map(\.snapshot)
        let exerciseNames = Exercise.names(for: programs.map(\.exerciseId), in: context)   // one fetch
        let names = Dictionary(programs.map { ($0.id, exerciseNames[$0.exerciseId] ?? $0.exerciseId) },
                               uniquingKeysWith: { first, _ in first })
        // Honours pauses, holds before planned sessions and an open workout, like the schedule itself.
        // Today's only: no header once today's GTG is done.
        let status = model.gtgScheduleInput()?.today(now: .now)
        let next = status?.nextPrompt
        List {
            if !programs.isEmpty {
                EddyListSection {
                    ForEach(programs, id: \.id) { program in
                        row(program, name: names[program.id] ?? program.exerciseId, sets: snapshots)
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(program) }
                                    .eddySwipeTint()
                            }
                            .swipeActions(edge: .leading) {
                                Button("Max test", systemImage: "trophy") { testingMax = program }
                                    .eddySwipeTint()
                            }
                            .contextMenu {
                                Button("Max test", systemImage: "trophy") { testingMax = program }
                                Button("Edit", systemImage: "pencil") { editing = program }
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(program) }
                                    .eddyMenuTint()
                            }
                    }
                } header: {
                    if let due = status?.dueSince {
                        EddyListHeader("Prompt " + GTGTodayCard.dueText(since: due, timeZone: timeZone).lowercased())
                    } else if let next {
                        EddyListHeader("Next prompt \(next.eddyTime(in: timeZone))")
                            .accessibilityIdentifier("gtgNextPrompt")
                    }
                }
            }
        }
        .eddyList()
        .overlay {
            if programs.isEmpty {
                EddyEmptyState(title: "No GTG programs", systemImage: "bell.badge",
                               message: "Tap + for easy sets through the day.")
            }
        }
        .eddySheet(item: $editing) { program in
            NavigationStack { GTGProgramEditorView(program: program) }
        }
        .eddySheet(item: $testingMax) { program in
            NavigationStack { GTGMaxTestSheet(program: program, exerciseName: GTGExerciseNames.name(for: program.exerciseId, in: context)) }
        }
    }

    private func row(_ program: GTGProgram, name: String, sets: [GTGSetSnapshot]) -> some View {
        GTGProgramRow(program: program, name: name,
                      today: GTGStats.today(sets, programId: program.id, now: .now, timeZone: timeZone)) {
            GTGProgramDetailView(program: program)
        }
    }

    private func delete(_ program: GTGProgram) {
        program.markDeleted()
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }
}
