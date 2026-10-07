import SwiftData
import SwiftUI

/// The "Time and reminder…" editor's state (pure, `PlanTimeDraftTests`).
struct PlanTimeDraft: Equatable {
    var hasTime: Bool
    /// Minutes after local midnight.
    var minutes: Int
    /// Minutes before the start, or nil for no reminder.
    var reminder: Int?
    /// Pre-fills a new reminder (`notifications.workout_reminders.default_remind_before_min`).
    let defaultReminder: Int

    /// A plan's own time and reminder always win; a plan without a time starts at 17:00 with the default reminder
    /// once a time is turned on.
    init(startTime: String?, remindBeforeMin: Int?, defaultReminder: Int) {
        hasTime = startTime != nil
        minutes = startTime.flatMap(NotificationScheduler.minutes(fromHHMM:)) ?? 17 * 60
        reminder = remindBeforeMin
        self.defaultReminder = defaultReminder
    }

    mutating func setHasTime(_ on: Bool) {
        if on, !hasTime, reminder == nil { reminder = defaultReminder }
        hasTime = on
    }

    /// What is saved: no time means no reminder.
    var result: (startTime: String?, remindBeforeMin: Int?) {
        hasTime ? (NotificationScheduler.hhmm(fromMinutes: minutes), reminder) : (nil, nil)
    }
}

/// Today's plan card › "Time and reminder…" (notifications spec §6.7), shown while the plan is `planned`. Lets the
/// user fix a time Claude got wrong; the change syncs, and Claude sees it on the plan.
struct PlanTimeSheet: View {
    let plan: PlannedWorkout
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlanTimeDraft
    @State private var errorMessage: String?

    init(plan: PlannedWorkout, defaultReminder: Int) {
        self.plan = plan
        _draft = State(initialValue: PlanTimeDraft(startTime: plan.startTime, remindBeforeMin: plan.remindBeforeMin,
                                                   defaultReminder: defaultReminder))
    }

    private var choices: [Int] {
        let base = NotificationSettingsView.reminderChoices
        guard let current = draft.reminder, !base.contains(current) else { return base }
        return (base + [current]).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    Toggle("Set a start time", isOn: Binding(get: { draft.hasTime }, set: { draft.setHasTime($0) }))
                        .accessibilityIdentifier("planHasTime")
                    if draft.hasTime {
                        DatePicker("Start", selection: timeBinding, displayedComponents: .hourAndMinute)
                            .accessibilityIdentifier("planStartTime")
                    }
                } footer: {
                    Text("In \(app.timeZone.identifier). Without a time there is no reminder, and grease-the-groove prompts are not held before this session.")
                }
                EddyListSection {
                    Picker("Reminder", selection: $draft.reminder) {
                        Text("None").tag(Int?.none)
                        ForEach(choices, id: \.self) { minutes in
                            Text(PlanTime.reminderLabel(minutes)).tag(Int?.some(minutes))
                        }
                    }
                    .disabled(!draft.hasTime)
                    .accessibilityIdentifier("planReminder")
                } footer: {
                    if !draft.hasTime { Text("Set a start time to add a reminder.") }
                }
            }
            .eddyForm()
            .navigationTitle("Time and reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).accessibilityIdentifier("savePlanTime").eddyBarKey(.primary) }.eddyBarKeys()
            }
            .alert("Couldn't save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        // Save asks for permission and closes this sheet: the explanation waits until it is gone.
        .notificationPrimer(presents: false)
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: draft.minutes / 60, minute: draft.minutes % 60, second: 0, of: .now) ?? .now },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    private func save() {
        let result = draft.result
        do {
            try TodayActions(host: app).setTime(plan, startTime: result.startTime, remindBeforeMin: result.remindBeforeMin)
            try context.save()
            app.notifications.acknowledgeLocalEdit(plan)
            if result.remindBeforeMin != nil {
                Task { await app.permissions.requestIfUndetermined(reason: .reminder) }
            }
            Task { await app.notifications.rescheduleAll(reason: "plan time") }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
