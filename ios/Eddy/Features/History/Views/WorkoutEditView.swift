import SwiftData
import SwiftUI

struct WorkoutEditView: View {
    let workoutId: UUID
    var onSaved: () -> Void

    struct EditableSet: Identifiable {
        let id: UUID
        let index: Int
        var draft: SetDraft
        let original: SetDraft
    }

    struct EditableBlock: Identifiable {
        let id: UUID
        let name: String
        let trackingType: String
        var sets: [EditableSet]
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var notes = ""
    @State private var startedAt = Date.now
    @State private var endedAt = Date.now
    @State private var blocks: [EditableBlock] = []
    @State private var deletedSetIds: Set<UUID> = []
    @State private var imperial = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                EddyListSection("Workout") {
                    TextField("Name", text: $name)
                    DatePicker("Started", selection: $startedAt)
                    DatePicker("Ended", selection: $endedAt, in: startedAt...)
                    TextField("Notes", text: $notes, axis: .vertical)
                }
                ForEach($blocks) { $block in
                    EddyListSection(block.name) {
                        ForEach($block.sets) { $row in
                            SetEditRow(row: $row, trackingType: block.trackingType, imperial: imperial)
                        }
                        .onDelete { offsets in
                            for index in offsets { deletedSetIds.insert(block.sets[index].id) }
                            block.sets.remove(atOffsets: offsets)
                        }
                    }
                }
                if let errorMessage {
                    EddyListSection { EddyWarning(errorMessage, style: .caption) }
                }
            }
            .eddyForm()
            .navigationTitle("Edit workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.eddyBarKey(.primary) }.eddyBarKeys()
            }
            .task { load() }
        }
    }

    private func load() {
        let store = HistoryStore(context: context)
        guard let workout = try? store.workout(id: workoutId) else { return }
        imperial = store.usesImperial()
        name = workout.name
        notes = workout.notes ?? ""
        startedAt = workout.startedAt
        endedAt = workout.endedAt ?? workout.startedAt
        blocks = ((try? store.workoutExercises(workoutId: workoutId)) ?? []).map { wex in
            let exercise = try? store.exercise(id: wex.exerciseId)
            let trackingType = exercise?.trackingType ?? TrackingTypes.weightReps
            let sets = ((try? store.sets(workoutExerciseId: wex.id)) ?? []).enumerated().map { index, set in
                let draft = SetDraft(set, trackingType: trackingType, imperial: imperial)
                return EditableSet(id: set.id, index: index, draft: draft, original: draft)
            }
            return EditableBlock(id: wex.id, name: exercise?.name ?? wex.exerciseId, trackingType: trackingType, sets: sets)
        }
    }

    private func save() {
        do {
            for block in blocks {
                for row in block.sets where row.draft != row.original { try WorkoutEditor.validate(row.draft) }
            }
            guard let workout = try HistoryStore(context: context).workout(id: workoutId) else { dismiss(); return }
            try WorkoutEditor.updateDetails(workout, name: name, notes: notes, startedAt: startedAt, endedAt: endedAt, in: context)
            for block in blocks {
                for row in block.sets where row.draft != row.original {
                    guard let set = try WorkoutEditor.set(id: row.id, in: context) else { continue }
                    try WorkoutEditor.apply(row.draft, original: row.original, to: set, trackingType: block.trackingType,
                                            imperial: imperial, in: context)
                }
            }
            for id in deletedSetIds {
                if let set = try WorkoutEditor.set(id: id, in: context) { try WorkoutEditor.deleteSet(set, in: context) }
            }
            onSaved()
            dismiss()
        } catch let error as WorkoutEditError {
            errorMessage = error.message
        } catch {
            errorMessage = "Couldn't save the workout. \(error.localizedDescription)"
        }
    }
}

private struct SetEditRow: View {
    @Binding var row: WorkoutEditView.EditableSet
    let trackingType: String
    let imperial: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("\(row.index + 1)")
                .font(.eddy(.caption))
                .foregroundStyle(.ink2)
                .frame(width: 20)
            if TrackingTypes.isHold(trackingType) {
                field("Seconds", $row.draft.hold)
            } else if trackingType != TrackingTypes.duration && trackingType != TrackingTypes.distanceDuration {
                field(trackingType == TrackingTypes.bodyweightReps ? "+\(massUnit)" : massUnit, $row.draft.weight)
                if trackingType == TrackingTypes.bodyweightReps {
                    field("−\(massUnit)", $row.draft.assist)
                }
                field("Reps", $row.draft.reps, decimal: false)
            }
            field("RIR", $row.draft.rir, decimal: false)
        }
    }

    private var massUnit: String { MeasureUnits.displayUnit(.mass, imperial: imperial) }

    private func field(_ label: String, _ text: Binding<String>, decimal: Bool = true) -> some View {
        // Grey Ledger input (as NumericField): `data` type over a 1 pt underline, no rounded box.
        TextField(label, text: text, prompt: Text(label).foregroundStyle(.ink2))
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.plain)
            .font(.eddy(.data))
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(.ink2).frame(height: 1) }
            .accessibilityLabel(label)
    }
}
