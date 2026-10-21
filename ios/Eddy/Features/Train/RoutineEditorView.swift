import SwiftData
import SwiftUI

/// Create or edit a routine: exercises, sets (type, rep range, load, RIR target), the default rest and each exercise's
/// own, supersets.
struct RoutineEditorView: View {
    let routine: Routine?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<RoutineFolder> { $0.deletedAt == nil }, sort: \RoutineFolder.sort)
    private var folders: [RoutineFolder]

    @State private var draft: RoutineDraft
    @State private var picking = false
    @State private var error: String?
    @State private var supersetTarget: SupersetTarget?
    /// The entries' exercises (name, thumbnail, tracking), fetched once per change of the exercise list: the body runs
    /// on every keystroke in a set field, and fetched one exercise per entry each time.
    @State private var cardMemo = RenderMemo<[String], [String: ExerciseCard]>()

    struct SupersetTarget: Identifiable {
        let id: UUID
    }

    init(routine: Routine?, initialFolderId: UUID?) {
        self.routine = routine
        var d = routine.map(RoutineDraft.init(routine:)) ?? RoutineDraft()
        if routine == nil { d.folderId = initialFolderId }
        _draft = State(initialValue: d)
    }

    private var cards: [String: ExerciseCard] {
        let ids = draft.entries.map(\.item.exerciseId)
        return cardMemo.value(for: ids) { Exercise.cards(for: ids, in: context) }
    }

    var body: some View {
        let cards = self.cards
        let runs = SupersetGrouping.runs(draft.entries.map(\.item.superset))
        NavigationStack {
            List {
                EddyListSection {
                    TextField("Routine name", text: $draft.name)
                        .accessibilityIdentifier("routineName")
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                    Picker("Folder", selection: $draft.folderId) {
                        Text("None").tag(UUID?.none)
                        ForEach(folders) { f in Text(f.name).tag(Optional(f.id)) }
                    }
                    // Exercises without a rest of their own use it; nil follows Settings' default rest.
                    Picker("Default rest", selection: $draft.restS) {
                        Text("Settings (\(RestDefaults.label(app.defaultRestS)))").tag(Int?.none)
                        ForEach(restChoices, id: \.self) { Text(RestDefaults.label($0)).tag(Int?.some($0)) }
                    }
                    .accessibilityIdentifier("routineDefaultRest")
                }
                ForEach(Array(draft.entries.enumerated()), id: \.element.id) { index, entry in
                    entrySection(index: index, entry: entry, exercise: cards[entry.item.exerciseId], run: runs[index])
                }
                EddyListSection {
                    EddyAddButton("Add exercise") { picking = true }
                        .accessibilityIdentifier("routineAddExercise")
                }
                if let error { EddyListSection { EddyWarning(error, style: .caption) } }
            }
            .eddyForm()
            // The set fields use the number pad, which has no return key: a scroll puts the keyboard away.
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(routine == nil ? "New routine" : "Edit routine")
            .diagnosticsScreen("Routine editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
                EddyConfirmItem(identifier: "routineSave",
                                isEnabled: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
            }
            .eddySheet(isPresented: $picking) {
                ExercisePickerView { exercise in
                    draft.addExercise(exercise.id, tracking: exercise.tracking, restS: nil)
                }
            }
            .eddySheet(item: $supersetTarget) { target in
                if let index = draft.entries.firstIndex(where: { $0.id == target.id }) {
                    let block = draft.entries[index].block
                    SupersetPickerSheet(
                        candidates: draft.entries.filter { $0.id != target.id && $0.block == block }.map {
                            .init(id: $0.id, name: cards[$0.item.exerciseId]?.name ?? $0.item.exerciseId,
                                  label: $0.item.superset)
                        },
                        selected: draft.supersetMembers(of: index)
                    ) { members in
                        if let i = draft.entries.firstIndex(where: { $0.id == target.id }) { draft.setSuperset(i, members: members) }
                    }
                }
            }
        }
    }

    /// An exercise's card. A superset's cards sit on one tray under its title, as in the live workout.
    @ViewBuilder
    private func entrySection(index: Int, entry: RoutineDraft.Entry, exercise: ExerciseCard?,
                              run: SupersetRun?) -> some View {
        let tracking = exercise?.tracking ?? .weightReps
        let label = entry.item.superset
        if let run, run.isFirst {
            Section {
                EddyTrayTopRow { SupersetTitle(label: run.label, count: run.count) }
            }
            .listSectionSeparator(.hidden)
        }
        EddyListSection {
            HStack {
                ExerciseCardHeader(name: exercise?.name ?? entry.item.exerciseId,
                                   thumbnail: exercise?.thumbnail)
                Spacer(minLength: 8)
                EddyMoreMenu("Exercise options") {
                    Picker("Block", selection: $draft.entries[index].block) {
                        ForEach(TemplateBlock.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.entries.count > 1 {
                        Button("Add to superset…", systemImage: "link") { supersetTarget = SupersetTarget(id: entry.id) }
                    }
                    if label != nil {
                        Button("Remove from superset") { draft.removeFromSuperset(index) }
                    }
                    if entry.item.restS != nil {
                        Button("Use default rest", systemImage: "timer") { draft.entries[index].item.restS = nil }
                    }
                    if index > 0 { Button("Move up") { draft.moveEntries(from: [index], to: index - 1) } }
                    if index + 1 < draft.entries.count { Button("Move down") { draft.moveEntries(from: [index], to: index + 2) } }
                    Button("Remove exercise", role: .destructive) { draft.removeEntry(at: index) }.eddyMenuTint()
                }
                .accessibilityIdentifier("routineExerciseMenu-\(index)")
            }
            ForEach(Array(entry.item.sets.enumerated()), id: \.offset) { setIndex, _ in
                TemplateSetEditor(set: $draft.entries[index].item.sets[setIndex], tracking: tracking,
                                  formatter: app.formatter, index: setIndex, showRIR: app.tracksRIR,
                                  equipment: exercise?.equipment ?? [])
                    .swipeActions {
                        Button("Delete", role: .destructive) { draft.removeSet(setIndex, from: index) }.eddySwipeTint()
                    }
            }
            Group {
                EddyAddButton("Add set") { draft.addSet(to: index) }
                // Without a rest of its own the exercise shows the default it follows; a step gives it its own.
                let ownRest = draft.entries[index].item.restS
                let rest = RestDefaults.resolve(item: ownRest, routine: draft.restS, settings: app.defaultRestS)
                Stepper(value: Binding(get: { rest }, set: { draft.entries[index].item.restS = $0 }),
                        in: 0...600, step: 15) {
                    Text("Rest \(RestDefaults.label(rest))" + (ownRest == nil ? " · default" : ""))
                }
                .accessibilityIdentifier("routineRest-\(index)")
                TextField("Notes", text: Binding(get: { draft.entries[index].item.notes ?? "" },
                                                 set: { draft.entries[index].item.notes = $0.isEmpty ? nil : $0 }))
            }
        }
        .environment(\.eddyOnTray, run.map { $0.isLast ? .last : .member })
    }

    /// The default rest's choices, with a value set elsewhere (by Claude) kept selectable.
    private var restChoices: [Int] {
        guard let restS = draft.restS, !RestDefaults.choices.contains(restS) else { return RestDefaults.choices }
        return (RestDefaults.choices + [restS]).sorted()
    }

    private func save() {
        do {
            try RoutineStore(context: context).save(draft, into: routine)
            dismiss()
        } catch {
            self.error = "Could not save: \(error)"
        }
    }
}

/// One template set row: type, rep range or hold, load, RIR target.
struct TemplateSetEditor: View {
    @Binding var set: TemplateSet
    let tracking: TrackingType
    let formatter: UnitFormatter
    let index: Int
    var showRIR = false
    /// The exercise's equipment: a hold, timed or carry set of an exercise with equipment (or one that already has a
    /// weight) gets a kg field (`SetTable.showsWeight`).
    var equipment: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(SetType.allCases, id: \.self) { t in Button(t.title) { set.type = t } }
                } label: {
                    Text(set.type == .normal ? "Set \(index + 1)" : set.type.title).font(.eddy(.body, weight: .bold))
                }
                Spacer()
                if showRIR {
                    Menu {
                        Button("No target") { set.rirTarget = nil }
                        ForEach(0...5, id: \.self) { r in Button(r == 5 ? "RIR 5+" : "RIR \(r)") { set.rirTarget = r } }
                    } label: {
                        Text(set.rirTarget.map { "RIR \($0 == 5 ? "5+" : String($0))" } ?? "RIR –").font(.eddy(.body))
                    }
                }
            }
            HStack {
                if tracking.usesReps {
                    IntField(label: "min", value: $set.repsMin)
                    Text("–")
                    IntField(label: "max", value: $set.repsMax)
                    Text("reps").foregroundStyle(.ink2)
                }
                if tracking.usesHold {
                    DoubleField(label: "sec", value: $set.holdS)
                    Text("s hold").foregroundStyle(.ink2)
                }
                if tracking == .duration || tracking == .distanceDuration {
                    DoubleField(label: "sec", value: $set.durationS)
                    Text("s").foregroundStyle(.ink2)
                }
                if tracking == .weightReps || SetTable.showsWeight(tracking: tracking, exerciseEquipment: equipment,
                                                                    target: SetTargets(set), previous: nil) {
                    WeightField(label: formatter.weightUnit, kg: $set.weightKg, formatter: formatter)
                    Text(formatter.weightUnit).foregroundStyle(.ink2)
                }
                if tracking == .bodyweightReps {
                    WeightField(label: "+\(formatter.weightUnit)", kg: $set.addedKg, formatter: formatter)
                    Text("added").foregroundStyle(.ink2)
                }
            }
            .font(.eddy(.body))
        }
    }
}
