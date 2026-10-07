import SwiftData
import SwiftUI

/// A done plan's best PR on Today: "PR · Bench Press · Heaviest weight: 105 kg  +2". Nothing when the workout set
/// none. Read once when the card appears (the same records as the finish screen).
struct DonePlanPRLine: View {
    let planId: UUID
    @Environment(\.modelContext) private var context
    @State private var top: PRHitRow?
    @State private var others = 0

    var body: some View {
        Group {
            if let top {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "trophy")
                        .font(.eddyIcon(size: 12, weight: .semibold))
                        .foregroundStyle(.ink)
                        .accessibilityHidden(true)
                    Text("PR · \(top.exerciseName) · \(top.label)")
                        .eddyText(.caption)
                        .foregroundStyle(.ink)
                    if others > 0 {
                        Text("+\(others)").eddyText(.caption).foregroundStyle(.ink2)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Personal record: \(top.exerciseName), \(top.label)"
                                    + (others > 0 ? ", and \(others) more" : ""))
                .accessibilityIdentifier("planPR")
            }
        }
        .task(id: planId) { load() }
    }

    private func load() {
        let id: UUID? = planId
        let workout = try? context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.plannedWorkoutId == id && $0.endedAt != nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])).first
        guard let workout else { return }
        let rows = (try? PRSummaryLoader.hits(workoutId: workout.id, store: HistoryStore(context: context))) ?? []
        top = PRSummaryLoader.top(rows)
        others = max(0, rows.count - 1)
    }
}
