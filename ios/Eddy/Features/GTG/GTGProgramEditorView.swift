import SwiftData
import SwiftUI

struct GTGProgramEditorView: View {
    let program: GTGProgram?
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var draft: GTGProgramDraft

    private static let dayLabels: [(iso: Int, label: String)] =
        [(1, "M"), (2, "T"), (3, "W"), (4, "T"), (5, "F"), (6, "S"), (7, "S")]

    /// `defaultWindow`: the user's new-program window (Settings › Notifications), for a new program.
    init(program: GTGProgram?, defaultWindow: NotificationPrefs.Window? = nil) {
        self.program = program
        _draft = State(initialValue: program.map(GTGProgramDraft.init(program:))
            ?? defaultWindow.map(GTGProgramDraft.init(window:)) ?? GTGProgramDraft())
    }

    var body: some View {
        Form {
            Section("Exercise") {
                NavigationLink {
                    GTGExercisePicker(selection: $draft.exerciseId)
                } label: {
                    LabeledContent("Exercise", value: draft.exerciseId.map { GTGExerciseNames.name(for: $0, in: context) } ?? "Choose")
                }
                Stepper("Reps per set: \(draft.repsPerSet)", value: $draft.repsPerSet, in: 1...100)
            }
            Section {
                DatePicker("Start", selection: timeBinding(\.windowStartMinutes), displayedComponents: .hourAndMinute)
                DatePicker("End", selection: timeBinding(\.windowEndMinutes), displayedComponents: .hourAndMinute)
                Stepper("Every \(draft.intervalMin) min", value: $draft.intervalMin, in: 15...480, step: 15)
                HStack {
                    ForEach(Self.dayLabels, id: \.iso) { day in
                        let on = draft.weekdays.contains(day.iso)
                        Button(day.label) {
                            if on { draft.weekdays.remove(day.iso) } else { draft.weekdays.insert(day.iso) }
                        }
                        .buttonStyle(.bordered)
                        .tint(on ? .accentColor : .secondary)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            } header: {
                Text("Window")
            } footer: {
                Text("\(draft.promptsPerDay) prompts a day. Prompts pause during a workout"
                     + (model.notificationPrefs.gtgPauseBeforeSessions ? " and before planned sessions that train the same muscles." : "."))
            }
            Section {
                Picker("Schedule", selection: $draft.scheduleMode) {
                    ForEach(GTGScheduleMode.allCases, id: \.self) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GTGProgramSummary.modeTitle(mode))
                            Text(GTGProgramSummary.modeChoice(mode, promptsPerDay: draft.promptsPerDay))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(mode)
                        .accessibilityIdentifier("gtgSchedule-\(mode.rawValue)")
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if draft.scheduleMode == .fitWindow {
                    Stepper("At least \(draft.minSpacingMin) min apart", value: $draft.minSpacingMin,
                            in: draft.minSpacingBounds, step: 5)
                        .accessibilityIdentifier("gtgMinSpacing")
                }
            } header: {
                Text("Schedule")
            } footer: {
                Text(draft.scheduleExplainer)
            }
            Section {
                Toggle("Active", isOn: $draft.active)
            }
            if let message = draft.validationMessage ?? draft.capacityWarning(horizonHours: model.notificationPrefs.gtgHorizonH) {
                Section { Text(message).foregroundStyle(draft.validationMessage == nil ? Color.secondary : Color.red) }
            }
        }
        .navigationTitle(program == nil ? "New GTG program" : "Edit GTG program")
        // Save asks for permission and closes this screen: the explanation waits until it is gone.
        .notificationPrimer(presents: false)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(draft.validationMessage != nil)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }

    private func timeBinding(_ keyPath: WritableKeyPath<GTGProgramDraft, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = draft[keyPath: keyPath]
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private func save() {
        if let program {
            draft.apply(to: program)
        } else if let created = draft.makeProgram() {
            context.insert(created)
        }
        try? context.save()
        Task {
            await model.permissions.requestIfUndetermined(reason: .gtgProgram)
            await model.notifications.rescheduleAll(reason: "program saved")
            await model.syncAfterGTGLog()
        }
        dismiss()
    }
}
