import SwiftData
import SwiftUI

/// "Max 12 → use 6 reps per set?" Shown until the user applies or keeps it.
struct GTGMaxSuggestionRow: View {
    let program: GTGProgram
    let exerciseName: String
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @State private var refresh = 0

    var body: some View {
        let _ = refresh
        if let suggested = GTGMath.pendingSuggestion(currentMax: program.currentMax, maxTestedAt: program.maxTestedAt,
                                                     repsPerSet: program.repsPerSet,
                                                     handledAt: GTGSuggestionLedger.handledAt(program.id)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("New \(exerciseName) max: \(program.currentMax ?? 0). Use \(suggested) reps per set (now \(program.repsPerSet))?")
                    .font(.subheadline)
                HStack {
                    Button("Use \(suggested)") {
                        program.repsPerSet = suggested
                        program.touch()
                        try? context.save()
                        markHandled()
                        Task { await model.syncAfterGTGLog() }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Keep \(program.repsPerSet)") { markHandled() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func markHandled() {
        if let tested = program.maxTestedAt { GTGSuggestionLedger.markHandled(program.id, at: tested) }
        refresh += 1
    }
}
