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
                Text("No new PRs this time.")
                    .foregroundStyle(.ink2)
            } else {
                ForEach(hits) { hit in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: "trophy")
                            .foregroundStyle(.ink)
                        VStack(alignment: .leading) {
                            Text(hit.exerciseName).font(.eddy(.headline))
                            Text(hit.label).font(.eddy(.body))
                                .accessibilityIdentifier("pr-\(hit.exerciseId)")
                        }
                    }
                }
            }
        }
        .task(id: workoutId) {
            hits = (try? PRSummaryLoader.hits(workoutId: workoutId, store: HistoryStore(context: context))) ?? []
        }
    }
}
