import SwiftData
import SwiftUI

struct WorkoutDetailView: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @State private var detail: WorkoutDetail?
    @State private var loaded = false

    var body: some View {
        List {
            if let detail {
                Section {
                    LabeledContent("Started", value: detail.startedAt.formatted(date: .abbreviated, time: .shortened))
                    if let ended = detail.endedAt {
                        LabeledContent("Duration", value: Duration.seconds(ended.timeIntervalSince(detail.startedAt))
                            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                    }
                    if let notes = detail.notes, !notes.isEmpty { Text(notes) }
                }
                ForEach(detail.blocks) { block in
                    Section {
                        ForEach(block.lines) { line in
                            Text(line.text).font(.body.monospacedDigit())
                        }
                        if let notes = block.notes, !notes.isEmpty {
                            Text(notes).font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text(block.exerciseName)
                    }
                }
            } else if loaded {
                ContentUnavailableView("Workout not found", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(detail?.name ?? "Workout")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
    }

    private func reload() {
        detail = try? WorkoutDetailLoader.load(workoutId: workoutId, store: HistoryStore(context: context))
        loaded = true
    }
}
