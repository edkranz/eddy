import AuthenticationServices
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false
    @State private var showTrainingStatusInfo = false
    @State private var appleLink: AppleLinkModel?
    @State private var strava: StravaSettingsModel?
    @State private var account: AccountDataModel?
    /// Device-local (UserDefaults, never synced), on by default.
    @AppStorage(FeedbackSettings.soundsKey) private var soundsOn = true
    @AppStorage(FeedbackSettings.hapticsKey) private var hapticsOn = true
    /// Three-finger swipe to report a bug (`BugReporter`): this iPhone only, off by default.
    @AppStorage(BugReporter.shakeKey) private var shakeToReport = false
    /// Grey Ledger: Book, Light, Dark or System; this iPhone only (spec §2).
    @AppStorage(EddyAppearance.storageKey) private var appearance: EddyAppearance = EddyAppearance.defaultValue
    @Query private var rejected: [RejectedChange]
    @Query(BodyMeasurement.latestWeight)   // only `first` is read: one row, not every weigh-in
    private var weights: [BodyMeasurement]
    private var rejectedChanges: Int { rejected.count }

    var body: some View {
        NavigationStack {
            if let userId = app.auth.userId, let settings = app.settings {
                form(SettingsStore(context: context, userId: userId), settings)
            } else {
                // The row is created at sign-in; this only covers a store wiped meanwhile.
                ProgressView().task { app.ensureSettingsRow() }
            }
        }
    }

    private func form(_ store: SettingsStore, _ s: UserSettings) -> some View {
        List {
            EddyListSection("Units and profile") {
                Picker("Units", selection: bind(store, s, \.units)) {
                    Text("Metric (kg)").tag(UnitSystem.metric.rawValue)
                    Text("Imperial (lb)").tag(UnitSystem.imperial.rawValue)
                }
                .accessibilityIdentifier("unitsPicker")
                NavigationLink {
                    TimeZonePicker(selection: bind(store, s, \.timezone))
                } label: {
                    LabeledContent("Time zone", value: s.timezone)
                }
                HStack {
                    Text("Training status")
                    Button { showTrainingStatusInfo = true } label: {
                        Image(systemName: "info.circle").foregroundStyle(.ink2)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About training status")
                    .accessibilityIdentifier("trainingStatusInfo")
                    .eddyPopover(isPresented: $showTrainingStatusInfo) {
                        Text(TrainingStatusInfo.text)
                            .font(.eddy(.body))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(idealWidth: 300)
                            .padding()
                            .presentationCompactAdaptation(.popover)
                    }
                    Spacer()
                    Picker("Training status", selection: bind(store, s, \.trainingStatus)) {
                        Text("Trained").tag("trained")
                        Text("Untrained").tag("untrained")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                NavigationLink("Muscle recovery") { MuscleOverridesView() }
            }
            EddyListSection("Health") {
                NavigationLink("Apple Health & heart rate") { HealthSettingsView(store: store, settings: s) }
                    .accessibilityIdentifier("healthSettings")
            }
            if let strava {
                StravaSettingsSection(model: strava, autoUpload: s.stravaAutoUpload, setAutoUpload: { on in
                    try? store.setStravaAutoUpload(on)
                    app.requestSync()
                }, visibility: { s.stravaVisibility($0) }, setVisibility: { visibility, kind in
                    try? store.setStravaVisibility(visibility, for: kind)
                    app.requestSync()
                }, isUITesting: app.isUITesting)
            }
            EddyListSection("Workout") {
                Stepper(value: bind(store, s, \.defaultRestS), in: 0...600, step: 15) {
                    LabeledContent("Default rest", value: TimeText.short(Double(s.defaultRestS)))
                }
                Stepper(value: Binding(get: { s.holdCountdownS }, set: { seconds in
                    try? store.setHoldCountdownS(seconds)
                    app.requestSync()
                }), in: UserSettings.holdCountdownRange) {
                    LabeledContent("Hold countdown", value: s.holdCountdownS == 0 ? "Off" : TimeText.short(Double(s.holdCountdownS)))
                }
                .accessibilityIdentifier("holdCountdown")
                Toggle("Log effort (RIR)", isOn: Binding(get: { s.tracksRIR }, set: { on in
                    try? store.setTracksRIR(on)
                    app.requestSync()
                }))
                .accessibilityIdentifier("trackRIR")
                NavigationLink("Bar and plates") { PlatesView(store: store, settings: s, formatter: s.formatter) }
                Stepper(value: bind(store, s, \.dumbbellIncrementKg), in: 0.5...10, step: 0.5) {
                    LabeledContent("Dumbbell step", value: s.formatter.format(kg: s.dumbbellIncrementKg))
                }
                .accessibilityIdentifier("dumbbellStep")
                Stepper(value: Binding(get: { s.cableIncrementKg ?? UserSettings.defaultStackIncrementKg }, set: { kg in
                    try? store.setCableIncrementKg(kg)
                    app.requestSync()
                }), in: UserSettings.stackIncrementRange, step: 0.5) {
                    LabeledContent("Cable step", value: s.cableIncrementKg.map { s.formatter.format(kg: $0) } ?? "Default")
                }
                .accessibilityIdentifier("cableStep")
                Stepper(value: Binding(get: { s.machineIncrementKg ?? UserSettings.defaultStackIncrementKg }, set: { kg in
                    try? store.setMachineIncrementKg(kg)
                    app.requestSync()
                }), in: UserSettings.stackIncrementRange, step: 0.5) {
                    LabeledContent("Machine step", value: s.machineIncrementKg.map { s.formatter.format(kg: $0) } ?? "Default")
                }
                .accessibilityIdentifier("machineStep")
                NavigationLink("Bands") { BandsView(store: store, settings: s, formatter: s.formatter) }
                NavigationLink("Equipment profiles") { EquipmentProfilesView(store: store) }
            }
            EddyListSection {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    LabeledContent("Notifications", value: NotificationSettingsView.summary(
                        prefs: s.notificationPrefs, permission: app.permissions.snapshot))
                }
                .accessibilityIdentifier("notificationSettings")
            }
            appearanceSection
            EddyListSection("Sounds and haptics") {
                Toggle("Sounds", isOn: Binding(get: { soundsOn }, set: { on in
                    soundsOn = on
                    SoundEffects.shared.isEnabled = on
                    app.feedbackSettingsChanged()   // pending rest-over and GTG prompts switch sound
                    if on { SoundEffects.shared.play(.setLogged) }
                }))
                .accessibilityIdentifier("soundsToggle")
                Toggle("Haptics", isOn: $hapticsOn)
                    .accessibilityIdentifier("hapticsToggle")
            } footer: {
                Text("On this iPhone only.")
            }
            ProteinSettingsSection(gPerKg: s.proteinGPerKg, bodyweightKg: weights.first?.value) { value in
                try? store.setProteinGPerKg(value)
                app.requestSync()
            }
            EddyListSection("Data") {
                NavigationLink("Import from Hevy") { HevyImportView() }
                // Status sits outside the button so it keeps the secondary colour instead of the tint.
                LabeledContent {
                    if app.isSyncing {
                        ProgressView()
                    } else {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(SyncStatusText.describe(lastSyncedAt: app.lastSyncedAt, now: context.date))
                        }
                        .accessibilityIdentifier("syncStatus")
                    }
                } label: {
                    Button("Sync now") { Task { await app.syncNow() } }
                        .disabled(app.isSyncing)
                        .accessibilityIdentifier("syncNow")
                }
                if let error = app.lastSyncError {
                    EddyWarning(error, style: .caption)
                }
                LabeledContent("Pending changes", value: "\(LocalStore.pendingChanges(context))")
                if rejectedChanges > 0 {
                    LabeledContent("Rejected by server", value: "\(rejectedChanges)")
                        .accessibilityIdentifier("rejectedChanges")
                }
            } footer: {
                if rejectedChanges > 0 {
                    Text("Refused changes stay on this iPhone. Edit one to retry.")
                }
            }
            EddyListSection("Agent") {
                // Titles only, as every other Settings row (no icons in settings-style rows).
                NavigationLink("Connect an agent") { AgentSetupView(model: .live(app: app)) }
                    .accessibilityIdentifier("connectAgent")
                NavigationLink("API keys") {
                    APIKeysView(service: app.isUITesting ? UITestAPIKeysService() : LiveAPIKeysService(client: app.api))
                }
                .accessibilityIdentifier("apiKeys")
                NavigationLink("Coach") {
                    CoachView(api: app.isUITesting ? UITestCoachService() : app.api, store: store, settings: s)
                }
                .accessibilityIdentifier("coach")
                NavigationLink("Coach notes") { CoachNotesView(store: store, settings: s) }
                    .accessibilityIdentifier("coachNotes")
            }
            if let appleLink { AppleLinkSection(model: appleLink) }
            EddyListSection("About") {
                Button("Report a bug…") { BugReporter.shared.present(trigger: .settings) }
                    .buttonStyle(.eddyLink())
                    .accessibilityIdentifier("reportBug")
                Toggle("Three-finger swipe to report a bug", isOn: $shakeToReport)
                    .accessibilityIdentifier("shakeToReport")
                NavigationLink("What’s new") { WhatsNewView(releases: Changelog.bundled().releases) }
                    .accessibilityIdentifier("whatsNew")
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
            }
            if let account {
                AccountSection(model: account)
            }
            EddyListSection {
                Button("Sign out", role: .destructive) { confirmSignOut = true }
                    .foregroundStyle(.ink)
            }
        }
        .eddyForm()
        .accountDataPresentations(account, onDeleted: { dismiss() })
        .navigationTitle("Settings")
        .diagnosticsScreen("Settings")
        .toolbar {
            EddyConfirmItem("Done") { dismiss() }
        }
        .task {
            // Once per Settings visit: the connection only changes from here (or on strava.com), so nothing polls.
            guard strava == nil else { return }
            let model = StravaSettingsModel(api: app.isUITesting ? UITestStravaService() : app.api)
            strava = model
            await model.load()
        }
        .task {
            guard account == nil else { return }
            let app = app
            account = AccountDataModel(
                api: app.isUITesting ? UITestAccountService() : app.api,
                syncFirst: { await app.refresh(afterLocalChange: true) },
                syncAfterImport: { await app.syncNow() },
                host: app)
        }
        .task {
            guard AppConfig.supportsSignInWithApple, !AppConfig.isUITesting, appleLink == nil else { return }
            let model = AppleLinkModel(api: app.api)
            appleLink = model
            await model.load()
        }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    await app.signOut()
                    dismiss()
                }
            }
        } message: {
            Text("Unsynced changes are removed from this iPhone.")
        }
    }

    /// Settings → Appearance: each paper with a one-line description; the chosen one gets an ink check.
    private var appearanceSection: some View {
        EddyListSection("Appearance") {
            ForEach(EddyAppearance.allCases) { choice in
                EddySelectRow(choice.title,
                              subtitle: choice.detail + (choice == EddyAppearance.defaultValue ? " · default" : ""),
                              isSelected: choice == appearance) {
                    appearance = choice
                }
                .accessibilityIdentifier("appearance-\(choice.rawValue)")
            }
        } footer: {
            Text(Self.appearanceFooter)
        }
    }

    /// True to what the Live Activities can see: the App Group (paid signing) shares the choice with them; without it
    /// (free signing, or a group that isn't provisioned) they follow the lock screen.
    static var appearanceFooter: String {
        EddySharedAppearance.groupDefaults() != nil
            ? "On this iPhone and its Live Activities."
            : "On this iPhone only."
    }

    /// Binding that writes through SettingsStore (touch + save) on every change.
    private func bind<T>(_ store: SettingsStore, _ s: UserSettings, _ kp: ReferenceWritableKeyPath<UserSettings, T>) -> Binding<T> {
        Binding(get: { s[keyPath: kp] }, set: { v in try? store.update { $0[keyPath: kp] = v } })
    }
}

/// Matches the engine's τ multipliers (backend/src/engine/params.ts TAU_STATUS_MULTIPLIER: trained 0.85, untrained 1.3).
enum TrainingStatusInfo {
    static let text = "Sets how fast the recovery model expects your muscles to recover: about 15% faster when trained, about 30% slower when untrained."
}

/// "Link Sign in with Apple" for an account created with an access key. Hidden once linked, and in
/// free-signing builds (AppleLinkModel.showsLinkRow).
struct AppleLinkSection: View {
    let model: AppleLinkModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if model.showsLinkRow || model.successMessage != nil {
            EddyListSection("Link Sign in with Apple") {
                if model.showsLinkRow {
                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = []
                    } onCompletion: { result in
                        Task { await model.handleAppleAuthorization(result) }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 44)
                    .disabled(model.isLinking)
                    .accessibilityIdentifier("linkSignInWithApple")
                    if model.isLinking { ProgressView() }
                }
                if let message = model.successMessage {
                    Label(message, systemImage: "checkmark").foregroundStyle(.ink)
                }
                if let error = model.errorMessage {
                    EddyWarning(error, style: .caption)
                }
            } footer: {
                if model.showsLinkRow {
                    Text("Sign in without your access key.")
                }
            }
        }
    }
}

struct TimeZonePicker: View {
    @Binding var selection: String
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = TimeZone.knownTimeZoneIdentifiers.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        List {
            if !ids.isEmpty {
                EddyListSection {
                    ForEach(ids, id: \.self) { id in
                        EddySelectRow(id, isSelected: id == selection) {
                            selection = id
                            dismiss()
                        }
                    }
                }
            }
        }
        .eddyList()
        .searchable(text: $search)
        .navigationTitle("Time zone")
        .diagnosticsScreen("Time zone")
    }
}

struct PlatesView: View {
    let store: SettingsStore
    let settings: UserSettings
    let formatter: UnitFormatter
    @State private var plates: [PlateSpec]
    @State private var barKg: Double?

    init(store: SettingsStore, settings: UserSettings, formatter: UnitFormatter) {
        self.store = store
        self.settings = settings
        self.formatter = formatter
        _plates = State(initialValue: settings.plates)
        _barKg = State(initialValue: settings.barKg)
    }

    var body: some View {
        List {
            EddyListSection("Bar") {
                LabeledContent("Bar (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $barKg, formatter: formatter)
                }
            }
            EddyListSection("Plates per side") {
                ForEach(plates.indices, id: \.self) { i in
                    HStack {
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { plates[i].kg }, set: { plates[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.ink2)
                        Stepper("× \(plates[i].count)", value: $plates[i].count, in: 0...20)
                    }
                }
                .onDelete { plates.remove(atOffsets: $0) }
                EddyAddButton("Add plate") { plates.append(PlateSpec(kg: 0, count: 2)) }
            }
        }
        .eddyForm()
        .navigationTitle("Bar and plates")
        .diagnosticsScreen("Bar and plates")
        .onDisappear {
            try? store.setPlates(plates)
            if let barKg, barKg > 0 { try? store.update { $0.barKg = barKg } }
        }
    }
}

struct BandsView: View {
    let store: SettingsStore
    let settings: UserSettings
    let formatter: UnitFormatter
    @State private var bands: [BandSpec]

    init(store: SettingsStore, settings: UserSettings, formatter: UnitFormatter) {
        self.store = store
        self.settings = settings
        self.formatter = formatter
        _bands = State(initialValue: settings.bands)
    }

    var body: some View {
        List {
            EddyListSection("Assistance per band") {
                ForEach(bands.indices, id: \.self) { i in
                    HStack {
                        TextField("Colour", text: $bands[i].color)
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { bands[i].kg }, set: { bands[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.ink2)
                    }
                }
                .onDelete { bands.remove(atOffsets: $0) }
                EddyAddButton("Add band") { bands.append(BandSpec(color: "", kg: 0)) }
            }
        }
        .eddyForm()
        .navigationTitle("Bands")
        .diagnosticsScreen("Bands")
        .onDisappear { try? store.setBands(bands) }
    }
}

struct EquipmentProfilesView: View {
    let store: SettingsStore
    @Query(filter: #Predicate<EquipmentProfile> { $0.deletedAt == nil }, sort: \EquipmentProfile.sort)
    private var profiles: [EquipmentProfile]
    @State private var editing: EquipmentProfile?
    @State private var creating = false

    var body: some View {
        List {
            if !profiles.isEmpty {
                EddyListSection {
                    ForEach(profiles) { p in
                        Button {
                            editing = p
                        } label: {
                            EddyRow(p.name, subtitle: EquipmentCatalog.describe(p.equipment), subtitleLines: 2)
                        }
                    }
                    .onDelete { idx in for i in idx { try? store.deleteProfile(profiles[i]) } }
                }
            }
        }
        .eddyList()
        .overlay {
            if profiles.isEmpty {
                EddyEmptyState(title: "No equipment profiles", message: "Plans can differ by where you train.",
                               action: .init("Add Gym, Home and Nothing") { try? store.addDefaultProfilesIfNone() })
            }
        }
        .navigationTitle("Equipment profiles")
        .diagnosticsScreen("Equipment profiles")
        .toolbar {
            EddyBarItem("New profile", systemImage: "plus") { creating = true }
        }
        .eddySheet(item: $editing) { p in EquipmentProfileEditor(store: store, profile: p) }
        .eddySheet(isPresented: $creating) { EquipmentProfileEditor(store: store, profile: nil) }
    }
}

struct EquipmentProfileEditor: View {
    let store: SettingsStore
    let profile: EquipmentProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var equipment: Set<String>
    @State private var weekdays: Set<Int>
    private static let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    init(store: SettingsStore, profile: EquipmentProfile?) {
        self.store = store
        self.profile = profile
        _name = State(initialValue: profile?.name ?? "")
        _equipment = State(initialValue: Set(profile?.equipment ?? []))
        _weekdays = State(initialValue: Set(profile?.defaultWeekdays ?? []))
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    TextField("Name", text: $name)
                }
                EddyListSection("Default on") {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Self.dayNames[d - 1], isOn: Binding(get: { weekdays.contains(d) },
                                                                  set: { if $0 { weekdays.insert(d) } else { weekdays.remove(d) } }))
                    }
                }
                EddyListSection("Equipment") {
                    ForEach(EquipmentCatalog.all, id: \.self) { e in
                        Toggle(EquipmentCatalog.title(e), isOn: Binding(get: { equipment.contains(e) },
                                                            set: { if $0 { equipment.insert(e) } else { equipment.remove(e) } }))
                    }
                }
            }
            .eddyForm()
            .navigationTitle(profile == nil ? "New profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
                EddyConfirmItem(isEnabled: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    if let profile {
                        try? store.updateProfile(profile, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                    } else if let p = try? store.addProfile(name: name, equipment: Array(equipment)) {
                        try? store.updateProfile(p, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                    }
                    dismiss()
                }
            }
        }
    }
}

/// A tab root's Settings key and the Settings sheet it opens. The sheet hangs off the screen, not the key: inside the
/// bar item every button inherits the key's style, and Settings' own buttons would have drawn as bar keys.
private struct SettingsToolbar: ViewModifier {
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                EddyBarItem(placement: .primaryAction) {
                    Button { showing = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("openSettings")
                }
            }
            .eddySheet(isPresented: $showing) { SettingsView() }
    }
}

extension View {
    /// A tab root's Settings key: the last key on the right of the top bar, the same on every tab. `.primaryAction`
    /// puts it after every `.topBarTrailing` key, the screen's own and its segments' (a separate `.topBarTrailing`
    /// toolbar would sit left of the keys of views nested inside it).
    func settingsToolbar() -> some View {
        modifier(SettingsToolbar())
    }
}
