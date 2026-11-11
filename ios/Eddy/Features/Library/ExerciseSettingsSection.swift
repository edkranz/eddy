import SwiftData
import SwiftUI

/// The exercise page's "Your settings": the athlete's rep range, load step, avoid / prefer marker and max-test
/// reminder for this exercise, and below them the coach's switches (ignore next target, suppressed warnings), which
/// are read-only with their reason and a Clear action. The app never switches those on. Every change is saved at once
/// through `ExerciseSettingsStore` and synced; setting everything back to default deletes the row.
struct ExerciseSettingsSection: View {
    let exerciseId: String
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil }) private var rows: [ExerciseSettings]
    @State private var errorMessage: String?
    /// The note while it is being typed. It is committed (and trimmed) only on submit, focus loss or leaving the
    /// screen, so a space between words survives and a half-typed note isn't saved or reported to the coach.
    @State private var noteText: String?
    @FocusState private var noteFocused: Bool

    /// What an option starts at when switched on from "Default".
    static let startingReps = 6...10
    static let startingLoadStepKg = 2.5
    static let startingMaxTestDays = 28

    private var row: ExerciseSettings? { rows.first { $0.exerciseId == exerciseId } }
    private var draft: ExerciseSettingsDraft { ExerciseSettingsDraft(exerciseId: exerciseId, row: row) }
    private var store: ExerciseSettingsStore { ExerciseSettingsStore(context: context) }

    var body: some View {
        let current = draft
        EddyListSection("Your settings") {
            Toggle("Own rep range", isOn: Binding(
                get: { current.repsMin != nil || current.repsMax != nil },
                set: { on in
                    edit {
                        $0.repsMin = on ? Self.startingReps.lowerBound : nil
                        $0.repsMax = on ? Self.startingReps.upperBound : nil
                    }
                }))
                .accessibilityIdentifier("ownRepRange")
            if current.repsMin != nil || current.repsMax != nil {
                let low = current.repsMin ?? current.repsMax ?? Self.startingReps.lowerBound
                let high = current.repsMax ?? current.repsMin ?? Self.startingReps.upperBound
                Stepper(value: Binding(get: { low }, set: { value in edit { $0.repsMin = value; $0.repsMax = high } }),
                        in: ExerciseSettingsStore.repsRange.lowerBound...high) {
                    LabeledContent("From", value: "\(low) reps")
                }
                .accessibilityIdentifier("repsMin")
                Stepper(value: Binding(get: { high }, set: { value in edit { $0.repsMin = low; $0.repsMax = value } }),
                        in: low...ExerciseSettingsStore.repsRange.upperBound) {
                    LabeledContent("To", value: "\(high) reps")
                }
                .accessibilityIdentifier("repsMax")
            }

            Toggle("Own load step", isOn: Binding(
                get: { current.loadIncrementKg != nil },
                set: { on in edit { $0.loadIncrementKg = on ? Self.startingLoadStepKg : nil } }))
                .accessibilityIdentifier("ownLoadStep")
            if let step = current.loadIncrementKg {
                Stepper(value: Binding(get: { step }, set: { value in edit { $0.loadIncrementKg = value } }),
                        in: ExerciseSettingsStore.loadStepRange, step: 0.5) {
                    LabeledContent("Step", value: app.formatter.format(kg: step))
                }
                .accessibilityIdentifier("loadStep")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Choose this exercise")
                EddyChips(options: Self.preferenceOptions,
                          selection: Binding(get: { current.preference }, set: { value in edit { $0.preference = value } })) {
                    Self.title(for: $0)
                }
                .accessibilityIdentifier("exercisePreference")
            }

            Toggle("Max test reminder", isOn: Binding(
                get: { current.maxTestIntervalDays != nil },
                set: { on in edit { $0.maxTestIntervalDays = on ? Self.startingMaxTestDays : nil } }))
                .accessibilityIdentifier("maxTestReminder")
            if let days = current.maxTestIntervalDays {
                Stepper(value: Binding(get: { days }, set: { value in edit { $0.maxTestIntervalDays = value } }),
                        in: ExerciseSettings.maxTestIntervalRange) {
                    LabeledContent("Every", value: "\(days) days")
                }
                .accessibilityIdentifier("maxTestDays")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("How I do it right now")
                TextField("e.g. slight knee bend, controlled swing", text: Binding(
                    get: { noteText ?? current.athleteNote ?? "" },
                    set: { noteText = $0 }), axis: .vertical)
                    .lineLimit(1...5)
                    .focused($noteFocused)
                    .onSubmit { commitNote() }
                    .onChange(of: noteFocused) { _, focused in if !focused { commitNote() } }
                    .onDisappear { commitNote() }
                    .accessibilityIdentifier("athleteNote")
            }
        } footer: {
            if let errorMessage {
                EddyWarning(errorMessage, style: .caption)
            } else {
                Text("Off means your plan or routine decides, then the default. Avoided exercises are left out of swaps and the exercise picker; the library still lists them, marked Avoid. Preferred ones come first. Your note tells your coach how you perform it, so it reads your reps correctly.")
            }
        }

        let switches = ExerciseSettingsSwitchLine.lines(for: row)
        if !switches.isEmpty {
            EddyListSection("Set by your coach") {
                ForEach(switches) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(line.text)
                            .eddyText(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Clear") { clear(line.kind) }
                            .buttonStyle(EddyChipStyle())
                            .accessibilityLabel(line.kind.clearLabel)
                            .accessibilityIdentifier(line.kind == .ignoreNextTarget ? "clearIgnoreNextTarget" : "clearSuppressedWarnings")
                    }
                }
            } footer: {
                Text("Your coach turns these on and gives the reason. Clearing one switches it off; the app never turns them on.")
            }
        }
    }

    static let preferenceOptions: [ExercisePreference?] = [.avoid, .prefer, nil]

    static func title(for preference: ExercisePreference?) -> String {
        switch preference {
        case .avoid: "Avoid"
        case .prefer: "Prefer"
        case nil: "Neither"
        }
    }

    private func edit(_ change: (inout ExerciseSettingsDraft) -> Void) {
        var next = draft
        change(&next)
        write { try store.save(next) }
    }

    private func commitNote() {
        guard let text = noteText else { return }
        noteText = nil
        guard ExerciseSettingsDraft.normalizedNote(text) != ExerciseSettingsDraft.normalizedNote(draft.athleteNote) else { return }
        edit { $0.athleteNote = text }
    }

    private func clear(_ kind: ExerciseSettingsSwitchLine.Kind) {
        write {
            switch kind {
            case .ignoreNextTarget: try store.clearIgnoreNextTarget(exerciseId)
            case .suppressWarnings: try store.clearSuppressedWarnings(exerciseId)
            }
        }
    }

    private func write(_ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
            app.requestSync()
        } catch ExerciseSettingsError.missingReason {
            errorMessage = "A switch from your coach has no reason, so this can't sync. Clear it first."
        } catch {
            errorMessage = "Couldn't save this change."
        }
    }
}
