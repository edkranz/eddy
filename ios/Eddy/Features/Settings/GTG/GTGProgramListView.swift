import SwiftData
import SwiftUI

struct GTGProgramListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<GTGProgram> { $0.deletedAt == nil }, sort: \GTGProgram.createdAt) private var programs: [GTGProgram]
    @State private var creating = false

    var body: some View {
        List {
            if programs.isEmpty {
                ContentUnavailableView("No GTG programs", systemImage: "bell.badge",
                                       description: Text("Add one to get prompts for easy sets through the day."))
            }
            ForEach(programs, id: \.id) { program in
                NavigationLink {
                    GTGProgramDetailView(program: program)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(GTGExerciseNames.name(for: program.exerciseId, in: context)).font(.headline)
                            if !program.active { Text("Paused").font(.caption).foregroundStyle(.secondary) }
                        }
                        Text(Self.summary(program)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        program.markDeleted()
                        try? context.save()
                        Task { await model.syncAfterGTGLog() }
                    }
                    Button(program.active ? "Pause" : "Resume") {
                        program.active.toggle()
                        program.touch()
                        try? context.save()
                        Task { await model.syncAfterGTGLog() }
                    }
                    .tint(.orange)
                }
            }
        }
        .navigationTitle("Grease the groove")
        .toolbar {
            Button("Add", systemImage: "plus") { creating = true }
        }
        .sheet(isPresented: $creating) {
            NavigationStack { GTGProgramEditorView(program: nil) }
        }
    }

    static func summary(_ program: GTGProgram) -> String {
        let names = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let days = program.weekdays == [1, 2, 3, 4, 5] ? "Weekdays"
            : program.weekdays.count == 7 ? "Every day"
            : program.weekdays.compactMap { (1...7).contains($0) ? names[$0] : nil }.joined(separator: " ")
        return "\(program.repsPerSet) reps · \(program.windowStart)–\(program.windowEnd) every \(program.intervalMin) min · \(days)"
    }
}
