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
        List {
            EddyListSection("Exercise") {
                NavigationLink {
                    GTGExercisePicker(selection: $draft.exerciseId)
                } label: {
                    LabeledContent("Exercise", value: draft.exerciseId.map { GTGExerciseNames.name(for: $0, in: context) } ?? "Choose")
                }
                Stepper("Reps per set: \(draft.repsPerSet)", value: $draft.repsPerSet, in: 1...100)
            }
            EddyListSection("Window") {
                DatePicker("Start", selection: $draft.windowStartMinutes.timeOfDay, displayedComponents: .hourAndMinute)
                DatePicker("End", selection: $draft.windowEndMinutes.timeOfDay, displayedComponents: .hourAndMinute)
                Stepper("Every \(draft.intervalMin) min", value: $draft.intervalMin, in: 15...480, step: 15)
                HStack(spacing: 4) {
                    ForEach(Self.dayLabels, id: \.iso) { day in
                        let on = draft.weekdays.contains(day.iso)
                        EddyChip(title: day.label, isSelected: on) {
                            if on { draft.weekdays.remove(day.iso) } else { draft.weekdays.insert(day.iso) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } footer: {
                Text("\(draft.promptsPerDay) prompts a day.")
            }
            EddyListSection("Schedule") {
                Picker("Schedule", selection: $draft.scheduleMode) {
                    ForEach(GTGScheduleMode.allCases, id: \.self) { mode in
                        EddyRow(GTGProgramSummary.modeTitle(mode),
                                subtitle: GTGProgramSummary.modeChoice(mode, promptsPerDay: draft.promptsPerDay),
                                prominence: .secondary)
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
            } footer: {
                Text(draft.scheduleExplainer)
            }
            EddyListSection("Max test") {
                Stepper("Test max every \(draft.maxTestIntervalDays) days", value: $draft.maxTestIntervalDays,
                        in: GTGMath.maxTestIntervalRange)
                    .accessibilityIdentifier("gtgMaxTestInterval")
            } footer: {
                Text("A \"Max test due\" row shows on the GTG card once your last test is older than this.")
            }
            EddyListSection {
                Toggle("Active", isOn: $draft.active)
            }
            if let message = draft.validationMessage ?? draft.capacityWarning(horizonHours: model.notificationPrefs.gtgHorizonH) {
                EddyListSection {
                    if draft.validationMessage != nil {
                        EddyWarning(message)
                    } else {
                        Text(message).foregroundStyle(.ink2)
                    }
                }
            }
        }
        .eddyForm()
        .navigationTitle(program == nil ? "New GTG program" : "Edit GTG program")
        .diagnosticsScreen("GTG program editor")
        // Save asks for permission and closes this screen: the explanation waits until it is gone.
        .notificationPrimer(presents: false)
        .toolbar {
            EddyCancelItem { dismiss() }
            EddyConfirmItem(isEnabled: draft.validationMessage == nil, action: save)
        }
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
