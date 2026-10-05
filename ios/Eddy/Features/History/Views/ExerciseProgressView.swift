import SwiftData
import SwiftUI

struct ExerciseProgressView: View {
    let exerciseId: String
    @Environment(\.modelContext) private var context
    @State private var state: ExerciseProgressState?
    @State private var loaded = false

    var body: some View {
        List {
            if let state {
                ExerciseProgressChartSection(state: state)
                recordsSection(state)
            } else if loaded {
                ContentUnavailableView("Exercise not found", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(state?.exerciseName ?? "Progress")
        .task {
            state = try? ExerciseProgressLoader.load(exerciseId: exerciseId, store: HistoryStore(context: context))
            loaded = true
        }
    }

    private func recordsSection(_ state: ExerciseProgressState) -> some View {
        Section("Personal records") {
            if state.result.prs.isEmpty {
                Text("No records yet.").foregroundStyle(.secondary)
            }
            ForEach(state.result.prs) { record in
                LabeledContent {
                    Text(PRFormatter.value(record, imperial: state.imperial)).monospacedDigit()
                } label: {
                    Text(PRFormatter.title(record, trackingType: state.trackingType, imperial: state.imperial))
                    Text(record.at.formatted(date: .abbreviated, time: .omitted))
                }
            }
        }
    }
}

/// The progress chart with its metric picker (also on the exercise page).
struct ExerciseProgressChartSection: View {
    let state: ExerciseProgressState
    @State private var metric: ProgressMetric = .e1rm

    var body: some View {
        let metrics = state.metrics
        Section {
            if metrics.count > 1 {
                Picker("Chart", selection: $metric) {
                    ForEach(metrics) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            ProgressChart(metric: metrics.contains(metric) ? metric : metrics[0], state: state)
                .frame(height: 220)
                .overlay {
                    if state.result.bestSets.isEmpty {
                        Text("Log this exercise to see progress.").foregroundStyle(.secondary)
                    }
                }
            if state.result.e1rm.contains(where: \.approximate) {
                Label("Orange: assisted, e1RM approximate.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if state.needsBodyweight {
                Label("Log your weight to see e1RM and volume.", systemImage: "scalemass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
