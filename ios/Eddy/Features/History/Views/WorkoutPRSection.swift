import SwiftData
import SwiftUI

/// "PRs hit" block for the post-finish summary (spec §10 Live workout → Finish).
struct WorkoutPRSection: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @State private var hits: [PRHitRow] = []

    var body: some View {
        EddyListSection("Personal records") {
            if hits.isEmpty {
                EddyEmptyRow("No new PRs this time")
            } else {
                ForEach(hits) { hit in
                    EddyRow(hit.exerciseName, details: [hit.label],
                            leading: Image(systemName: "trophy").accessibilityHidden(true))
                        // One element: VoiceOver reads the exercise with its record.
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("pr-\(hit.exerciseId)")
                }
            }
        }
        .task(id: workoutId) {
            hits = (try? PRSummaryLoader.hits(workoutId: workoutId, store: HistoryStore(context: context))) ?? []
        }
    }
}
