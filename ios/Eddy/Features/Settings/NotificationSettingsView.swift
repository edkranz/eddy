import SwiftData
import SwiftUI
import UIKit

/// Settings › Notifications (notifications spec §5.2): one screen for every notification. The choices sync (Claude reads
/// and changes them through get_settings / update_settings); "Deliver on this iPhone" stays on this device.
struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Query(filter: #Predicate<GTGProgram> { $0.deletedAt == nil }, sort: \GTGProgram.createdAt) private var programs: [GTGProgram]
    @AppStorage(NotificationDeviceSettings.deliverOnThisDeviceKey) private var deliverOnThisDevice = true
    /// The programs' exercise names, fetched once per change of the program list: every stepper tap redraws the screen.
    @State private var nameMemo = RenderMemo<[String], [String: String]>()

    private var programNames: [String: String] {
        let ids = programs.map(\.exerciseId)
        return nameMemo.value(for: ids) { Exercise.names(for: ids, in: context) }
    }

    /// The Settings row's trailing value.
    static func summary(prefs: NotificationPrefs, permission: NotificationSettingsSnapshot) -> String {
        if permission.status == .denied { return "Off in iOS Settings" }
        return prefs.enabled ? "On" : "Off"
    }

    /// Options shared with the plan's "Time and reminder…" editor.
    static let reminderChoices = [0, 15, 30, 60, 120, 1440]

    var body: some View {
        Group {
            if let userId = app.auth.userId, let settings = app.settings {
                form(SettingsStore(context: context, userId: userId), settings)
            } else {
                // The row is created at sign-in; this only covers a store wiped meanwhile.
                ProgressView().task { app.ensureSettingsRow() }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.permissions.refresh() }
    }

    private func form(_ store: SettingsStore, _ settings: UserSettings) -> some View {
        let prefs = settings.notificationPrefs
        let permission = app.permissions.snapshot
        let activitiesOff = !app.permissions.liveActivitiesEnabled
        return List {
            PermissionBanner(snapshot: permission, request: { Task { await app.permissions.request() } }, openSettings: openSettings)

            if TimeZone.current.identifier != settings.timezone {
                EddyListSection {
                    Text("Your iPhone is in \(TimeZone.current.identifier) but Eddy uses \(settings.timezone). Notifications follow \(settings.timezone).")
                        .font(.eddy(.body))
                    Button("Switch to \(TimeZone.current.identifier)") {
                        try? store.update { $0.timezone = TimeZone.current.identifier }
                        app.notificationSettingsChanged()
                    }
                    .accessibilityIdentifier("switchTimeZone")
                }
            }

            EddyListSection {
                Toggle("Allow notifications", isOn: bind(store, prefs, \.enabled))
                    .accessibilityIdentifier("notificationsMaster")
            }

            Group {
                EddyListSection {
                    Toggle("Workout reminders", isOn: bind(store, prefs, \.workoutReminders))
                    Toggle("Plan ready", isOn: bind(store, prefs, \.planReady))
                } header: {
                    EddyListHeader("Workouts")
                } footer: {
                    Text("Reminders need a start time on the plan.")
                }

                EddyListSection {
                    Toggle("Live Activity", isOn: bind(store, prefs, \.liveActivity))
                        .disabled(activitiesOff)
                    Picker("Rest-over alert", selection: bind(store, prefs, \.restAlert)) {
                        Text("Sound and banner").tag(NotificationPrefs.RestAlert.sound)
                        Text("Banner only").tag(NotificationPrefs.RestAlert.silent)
                        Text("Off").tag(NotificationPrefs.RestAlert.off)
                    }
                    if permission.timeSensitiveSupported, prefs.restAlert != .off {
                        Toggle("Break through Focus", isOn: bind(store, prefs, \.timeSensitive))
                    }
                    Toggle("Personal records", isOn: bind(store, prefs, \.personalRecords))
                        .accessibilityIdentifier("personalRecords")
                } header: {
                    EddyListHeader("Live workout")
                } footer: {
                    liveWorkoutFooter(permission: permission, activitiesOff: activitiesOff)
                }

                gtgSection(store, prefs, activitiesOff: activitiesOff)
                timingSection(store, prefs)
            }
            .disabled(!prefs.enabled)

            EddyListSection("This iPhone") {
                Toggle("Deliver on this iPhone", isOn: Binding(get: { deliverOnThisDevice }, set: { on in
                    deliverOnThisDevice = on
                    app.notificationSettingsChanged()
                }))
                .accessibilityIdentifier("deliverOnThisDevice")
                Button("Send a test notification") { Task { await app.notifications.sendTestNotification() } }
                    .disabled(!permission.canSchedule)
                Button("iOS notification settings") { openSettings() }
            }
        }
        .eddyForm()
    }

    @ViewBuilder
    private func liveWorkoutFooter(permission: NotificationSettingsSnapshot, activitiesOff: Bool) -> some View {
        if activitiesOff {
            Text("Live Activities are turned off in iOS Settings.")
        } else if permission.timeSensitiveSupported, permission.canSchedule, !permission.timeSensitive {
            Text("Time Sensitive is off in iOS Settings, so the rest-over alert waits for Focus.")
        } else {
            Text("The next set and rest on the lock screen, and a cheer when a set beats your best.")
        }
    }

    @ViewBuilder
    private func gtgSection(_ store: SettingsStore, _ prefs: NotificationPrefs, activitiesOff: Bool) -> some View {
        EddyListSection {
            Toggle("Prompts", isOn: bind(store, prefs, \.gtgEnabled))
            if prefs.gtgEnabled {
                let names = programNames
                ForEach(programs, id: \.id) { program in
                    GTGProgramSettingsRow(program: program, name: names[program.exerciseId] ?? program.exerciseId)
                }
                Toggle("Show today's progress", isOn: bind(store, prefs, \.gtgShowProgress))
                Toggle("Lock-screen summary (Live Activity)", isOn: bind(store, prefs, \.gtgLiveActivity))
                    .disabled(activitiesOff)
                Toggle("Hold before planned sessions", isOn: bind(store, prefs, \.gtgPauseBeforeSessions))
                if prefs.gtgPauseBeforeSessions {
                    Toggle("Whole day when Eddy flags GTG fatigue", isOn: bind(store, prefs, \.gtgFatigueHoldAllDay))
                }
                Toggle("Tell me when prompts are held", isOn: bind(store, prefs, \.gtgNotifyPauses))
                Toggle("Pause on rest days", isOn: bind(store, prefs, \.gtgPauseOnRestDays))
                    .accessibilityIdentifier("gtgPauseOnRestDays")
                NavigationLink {
                    GTGDefaultWindowView(window: prefs.gtgDefaultWindow) { window in
                        try? store.setNotificationPrefs { $0.gtgDefaultWindow = window }
                        app.notificationSettingsChanged()
                    }
                } label: {
                    LabeledContent("New program defaults",
                                   value: "\(prefs.gtgDefaultWindow.start)–\(prefs.gtgDefaultWindow.end), \(prefs.gtgDefaultWindow.intervalMin) min")
                }
            }
        } header: {
            EddyListHeader("Grease the groove")
        } footer: {
            if prefs.gtgEnabled, prefs.gtgPauseBeforeSessions {
                Text("For planned workouts with a start time that train the same muscles: prompts stop \(prefs.gtgPauseLeadH) h before and resume \(prefs.gtgResumeAfterH) h after the start (set under Timing).\(prefs.gtgFatigueHoldAllDay ? " If Eddy's plan check flagged GTG fatigue, prompts hold from the start of that day." : "")")
            }
        }
    }

    /// Every user-meaningful timing in one place (synced; the server checks the same ranges).
    private func timingSection(_ store: SettingsStore, _ prefs: NotificationPrefs) -> some View {
        EddyListSection {
            Picker("Suggested reminder", selection: bind(store, prefs, \.defaultRemindBeforeMin)) {
                ForEach(Self.reminderChoices + (Self.reminderChoices.contains(prefs.defaultRemindBeforeMin) ? [] : [prefs.defaultRemindBeforeMin]),
                        id: \.self) { minutes in
                    Text(PlanTime.reminderLabel(minutes)).tag(minutes)
                }
            }
            stepper("Reminder snooze", value: bind(store, prefs, \.reminderSnoozeMin), range: NotificationPrefs.Range.reminderSnoozeMin,
                    step: 5, text: "\(prefs.reminderSnoozeMin) min")
            stepper("Rest alert early by", value: bind(store, prefs, \.restAlertLeadS), range: NotificationPrefs.Range.restAlertLeadS,
                    step: 5, text: prefs.restAlertLeadS == 0 ? "At the end" : "\(prefs.restAlertLeadS) s")
            stepper("Rest +/− buttons", value: bind(store, prefs, \.restAdjustS), range: NotificationPrefs.Range.restAdjustS,
                    step: 5, text: "\(prefs.restAdjustS) s")
            // The finished workout's Live Activity: gone with the workout (0, the default), or kept a while.
            stepper("Remove finished workout", value: bind(store, prefs, \.finishedDismissMin),
                    range: NotificationPrefs.Range.finishedDismissMin, step: 5,
                    text: prefs.finishedDismissMin == 0 ? "Immediately" : "After \(prefs.finishedDismissMin) min")
            stepper("GTG hold before session", value: bind(store, prefs, \.gtgPauseLeadH), range: NotificationPrefs.Range.pauseLeadH,
                    step: 1, text: "\(prefs.gtgPauseLeadH) h")
            stepper("GTG resume after start", value: bind(store, prefs, \.gtgResumeAfterH), range: NotificationPrefs.Range.resumeAfterH,
                    step: 1, text: "\(prefs.gtgResumeAfterH) h")
            stepper("GTG snooze", value: bind(store, prefs, \.gtgSnoozeMin), range: NotificationPrefs.Range.gtgSnoozeMin,
                    step: 5, text: "\(prefs.gtgSnoozeMin) min")
            stepper("GTG prompts scheduled ahead", value: bind(store, prefs, \.gtgHorizonH), range: NotificationPrefs.Range.horizonH,
                    step: 12, text: "\(prefs.gtgHorizonH) h")
        } header: {
            EddyListHeader("Timing")
        } footer: {
            Text("A reminder your agent set on a plan always wins.")
        }
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, text: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            LabeledContent(title, value: text)
        }
    }

    /// Writes through SettingsStore, then syncs and reschedules.
    private func bind<T>(_ store: SettingsStore, _ prefs: NotificationPrefs, _ keyPath: WritableKeyPath<NotificationPrefs, T>) -> Binding<T> {
        Binding(get: { prefs[keyPath: keyPath] }, set: { value in
            try? store.setNotificationPrefs { $0[keyPath: keyPath] = value }
            app.notificationSettingsChanged()
        })
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
    }
}

/// The banner at the top of Notifications for each permission state (spec §5.3).
private struct PermissionBanner: View {
    let snapshot: NotificationSettingsSnapshot
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        switch snapshot.status {
        case .notDetermined:
            EddyListSection {
                Text("Eddy hasn't asked for notifications yet. Nothing is scheduled until you turn them on.")
                Button("Turn on notifications", action: request).accessibilityIdentifier("turnOnNotifications")
            }
        case .denied:
            EddyListSection {
                Text("Notifications are off for Eddy in iOS Settings. Reminders, rest alerts and GTG prompts are not delivered.")
                Button("Open Settings", action: openSettings)
            }
        case .provisional:
            EddyListSection {
                Text("Notifications arrive quietly in Notification Centre.")
                Button("Show on lock screen", action: request)
            }
        default:
            if !snapshot.lockScreen {
                EddyListSection {
                    Text("Lock-screen display is off, so GTG prompts can't be logged from the lock screen.")
                    Button("Open Settings", action: openSettings)
                }
            }
        }
    }
}

/// One GTG program on the Notifications screen: its schedule, prompts a day and an active switch; opens the editor.
private struct GTGProgramSettingsRow: View {
    let program: GTGProgram
    /// The exercise's name (the screen looks every program's up in one fetch).
    let name: String
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context

    var body: some View {
        let draft = GTGProgramDraft(program: program)
        HStack {
            NavigationLink {
                GTGProgramEditorView(program: program)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text("\(program.windowStart)–\(program.windowEnd) · every \(program.intervalMin) min · \(draft.promptsPerDay)/day")
                        .font(.eddy(.caption)).foregroundStyle(.ink2)
                }
            }
            Toggle("Active", isOn: Binding(get: { program.active }, set: { on in
                program.active = on
                program.touch()
                try? context.save()
                app.requestSync()
            }))
            .labelsHidden()
        }
    }
}

/// "New program defaults": the window new GTG programs (and Claude's create_gtg_program) start with.
private struct GTGDefaultWindowView: View {
    @State private var start: Int
    @State private var end: Int
    @State private var interval: Int
    let save: (NotificationPrefs.Window) -> Void

    init(window: NotificationPrefs.Window, save: @escaping (NotificationPrefs.Window) -> Void) {
        _start = State(initialValue: NotificationScheduler.minutes(fromHHMM: window.start) ?? 9 * 60)
        _end = State(initialValue: NotificationScheduler.minutes(fromHHMM: window.end) ?? 17 * 60)
        _interval = State(initialValue: window.intervalMin)
        self.save = save
    }

    var body: some View {
        List {
            EddyListSection {
                DatePicker("Start", selection: time($start), displayedComponents: .hourAndMinute)
                DatePicker("End", selection: time($end), displayedComponents: .hourAndMinute)
                Stepper("Every \(interval) min", value: $interval, in: NotificationPrefs.Range.windowIntervalMin, step: 15)
            } footer: {
                Text(end > start ? "Used when you or your agent create a GTG program without a window." : "End must be after start.")
            }
        }
        .eddyForm()
        .navigationTitle("New program defaults")
        .onDisappear {
            guard end > start else { return }
            save(NotificationPrefs.Window(start: NotificationScheduler.hhmm(fromMinutes: start),
                                          end: NotificationScheduler.hhmm(fromMinutes: end), intervalMin: interval))
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }
}
