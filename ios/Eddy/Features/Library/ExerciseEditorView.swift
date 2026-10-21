import SwiftData
import SwiftUI

/// Create or edit a custom exercise: muscles with roles and tracking type.
struct ExerciseEditorView: View {
    let exercise: Exercise?
    let onSave: (Exercise) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var draft: ExerciseDraft

    init(exercise: Exercise?, initialName: String, onSave: @escaping (Exercise) -> Void) {
        self.exercise = exercise
        self.onSave = onSave
        _draft = State(initialValue: exercise.map(ExerciseDraft.init(exercise:)) ?? ExerciseDraft(name: initialName))
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    TextField("Name", text: $draft.name).accessibilityIdentifier("exerciseName")
                    Picker("Category", selection: $draft.category) {
                        ForEach(ExerciseCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Tracking", selection: $draft.trackingType) {
                        ForEach(TrackingType.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.trackingType == .bodyweightReps {
                        LabeledContent("Bodyweight factor") {
                            DoubleField(label: "1.0", value: $draft.bwFactor)
                        }
                    }
                    Toggle("Straight-arm", isOn: $draft.straightArm)
                    Toggle("Eccentric-heavy", isOn: $draft.eccentricHeavy)
                }
                EddyListSection("Equipment (none = bodyweight)") {
                    ForEach(EquipmentCatalog.all, id: \.self) { e in
                        Toggle(EquipmentCatalog.title(e), isOn: Binding(
                            get: { draft.equipment.contains(e) },
                            set: { if $0 { draft.equipment.insert(e) } else { draft.equipment.remove(e) } }))
                    }
                }
                EddyListSection("Or with…") {
                    ForEach(draft.alternatives.indices, id: \.self) { index in
                        NavigationLink {
                            AlternativeEquipmentView(selection: Binding(
                                get: { Set(draft.alternatives.indices.contains(index) ? draft.alternatives[index] : []) },
                                set: { if draft.alternatives.indices.contains(index) { draft.alternatives[index] = $0.sorted() } }))
                        } label: {
                            Text(ExerciseDraft.describe(alternative: draft.alternatives[index]))
                        }
                    }
                    .onDelete { draft.alternatives.remove(atOffsets: $0) }
                    Button("Add another way") { draft.alternatives.append([]) }
                        .buttonStyle(.eddyLink(.add))
                        .accessibilityIdentifier("addAlternativeEquipment")
                } footer: {
                    Text("Other equipment that does this exercise instead. An empty set means no equipment.")
                }
                EddyListSection("Muscles") {
                    ForEach(muscles) { m in
                        Picker(m.name, selection: Binding(
                            get: { draft.roles[m.id] },
                            set: { draft.roles[m.id] = $0 })) {
                            Text("–").tag(MuscleRole?.none)
                            Text("Primary").tag(MuscleRole?.some(.primary))
                            Text("Secondary").tag(MuscleRole?.some(.secondary))
                        }
                    }
                }
                EddyListSection("Instructions (one step per line)") {
                    TextEditor(text: $draft.instructions).frame(minHeight: 100)
                }
                if let message = draft.validationMessage {
                    EddyListSection { Text(message).foregroundStyle(.ink2) }
                }
            }
            .eddyForm()
            .navigationTitle(exercise == nil ? "New exercise" : "Edit exercise")
            .diagnosticsScreen("Exercise editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
                EddyConfirmItem(isEnabled: draft.validationMessage == nil) { save() }
            }
        }
    }

    private func save() {
        guard let userId = app.auth.userId,
              let saved = try? draft.save(into: exercise, userId: userId, in: context) else { return }
        onSave(saved)
        dismiss()
    }
}

/// One alternative equipment set of a custom exercise: the exercise is doable with exactly these, or with none (all off).
private struct AlternativeEquipmentView: View {
    @Binding var selection: Set<String>

    var body: some View {
        List {
            EddyListSection("Equipment (none = bodyweight)") {
                ForEach(EquipmentCatalog.all, id: \.self) { e in
                    Toggle(EquipmentCatalog.title(e), isOn: Binding(
                        get: { selection.contains(e) },
                        set: { if $0 { selection.insert(e) } else { selection.remove(e) } }))
                }
            }
        }
        .eddyForm()
        .navigationTitle("Or with…")
        .diagnosticsScreen("Alternative equipment")
        .navigationBarTitleDisplayMode(.inline)
    }
}
