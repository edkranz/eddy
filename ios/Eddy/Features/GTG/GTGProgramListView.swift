import SwiftData
import SwiftUI

/// Train → GTG: the next prompt, then every program with its schedule, today's sets and reps and an active toggle.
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
        let since = Date.now.addingTimeInterval(-36 * 3600)
        _recent = Query(filter: #Predicate<GTGSet> { $0.at >= since && $0.deletedAt == nil })
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }

    var body: some View {
        let snapshots = recent.map(\.snapshot)
        let names = Dictionary(programs.map { ($0.id, GTGExerciseNames.name(for: $0.exerciseId, in: context)) },
                               uniquingKeysWith: { first, _ in first })
        let next = GTGStats.nextPrompt(for: programs.filter(\.active).map { $0.snapshot(exerciseName: names[$0.id] ?? $0.exerciseId) },
                                       now: .now, timeZone: timeZone)
        List {
            Section {
                ForEach(programs, id: \.id) { program in
                    row(program, name: names[program.id] ?? program.exerciseId, sets: snapshots)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(program) }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Max test", systemImage: "trophy") { testingMax = program }
                                .tint(.orange)
                        }
                        .contextMenu {
                            Button("Max test", systemImage: "trophy") { testingMax = program }
                            Button("Edit", systemImage: "pencil") { editing = program }
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(program) }
                        }
                }
            } header: {
                if let next {
                    Text("Next prompt \(next.formatted(date: .omitted, time: .shortened))")
                        .accessibilityIdentifier("gtgNextPrompt")
                }
            }
        }
        .overlay {
            if programs.isEmpty {
                ContentUnavailableView("No GTG programs", systemImage: "bell.badge",
                                       description: Text("Tap + for easy sets through the day."))
            }
        }
        .sheet(item: $editing) { program in
            NavigationStack { GTGProgramEditorView(program: program) }
        }
        .sheet(item: $testingMax) { program in
            NavigationStack { GTGMaxTestSheet(program: program, exerciseName: GTGExerciseNames.name(for: program.exerciseId, in: context)) }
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
                    Text(name).font(.headline)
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
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
