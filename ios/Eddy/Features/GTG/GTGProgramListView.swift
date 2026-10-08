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
        // Honours pauses, holds before planned sessions and an open workout or guided session, like the schedule itself.
        // Today's only: no header once today's GTG is done.
        let next = model.gtgScheduleInput()?.today(now: .now).nextPrompt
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
                    if let next {
                        EddyListHeader("Next prompt \(next.formatted(date: .omitted, time: .shortened))")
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
        .sheet(item: $editing) { program in
            NavigationStack { GTGProgramEditorView(program: program) }.presentationBackground(.paper)
        }
        .sheet(item: $testingMax) { program in
            NavigationStack { GTGMaxTestSheet(program: program, exerciseName: GTGExerciseNames.name(for: program.exerciseId, in: context)) }
                .presentationBackground(.paper)
        }
    }

    private func row(_ program: GTGProgram, name: String, sets: [GTGSetSnapshot]) -> some View {
        let snapshot = program.snapshot(exerciseName: name)
        let today = GTGStats.today(sets, programId: program.id, now: .now, timeZone: timeZone)
        return HStack(spacing: 12) {
            NavigationLink {
                GTGProgramDetailView(program: program)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.eddy(.headline))
                    Group {
                        // One line when it fits; on narrow phones the days drop to their own line.
                        ViewThatFits(in: .horizontal) {
                            Text(GTGProgramSummary.schedule(snapshot)).lineLimit(1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(GTGProgramSummary.repsAndWindow(snapshot))
                                Text(GTGProgramSummary.days(snapshot.weekdays))
                            }
                        }
                        Text(GTGProgramSummary.today(today))
                    }
                    .font(.eddy(.caption))
                    .foregroundStyle(.ink2)
                }
            }
            .accessibilityIdentifier("gtg-program-\(name)")
            Toggle("Active", isOn: Binding(get: { program.active }, set: { setActive(program, $0) }))
                .labelsHidden()
                .accessibilityIdentifier("gtg-active-\(name)")
        }
    }

    private func setActive(_ program: GTGProgram, _ active: Bool) {
        program.active = active
        program.touch()
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }

    private func delete(_ program: GTGProgram) {
        program.markDeleted()
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }
}
