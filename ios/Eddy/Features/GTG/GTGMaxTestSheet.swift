import SwiftData
import SwiftUI

struct GTGMaxTestSheet: View {
    let program: GTGProgram
    let exerciseName: String
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var reps: Int
    @State private var saved: GTGMaxUpdate?

    init(program: GTGProgram, exerciseName: String) {
        self.program = program
        self.exerciseName = exerciseName
        _reps = State(initialValue: max(1, program.currentMax ?? program.repsPerSet * 2))
    }

    var body: some View {
        List {
            if let saved {
                EddyListSection("Saved") {
                    Text("Max \(saved.maxReps) \(exerciseName). Suggested GTG sets: \(saved.suggestedRepsPerSet) reps (about 50%).")
                    GTGMaxSuggestionRow(program: program, exerciseName: exerciseName)
                    Button("Done") { dismiss() }
                }
            } else {
                EddyListSection {
                    Stepper("Max reps: \(reps)", value: $reps, in: 1...200)
                } footer: {
                    Text("One all-out set after a warm-up.")
                }
                EddyListSection {
                    Button("Save max test") {
                        saved = try? GTGMaxTests.recordMaxTest(program: program, reps: reps, exerciseName: exerciseName, in: context)
                        Task { await model.syncAfterGTGLog() }
                    }
                }
            }
        }
        .eddyForm()
        .navigationTitle("Max test")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.eddyBarKey() }.eddyBarKeys()
        }
    }
}
