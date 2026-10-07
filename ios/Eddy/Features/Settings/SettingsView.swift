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
    /// Device-local (UserDefaults, never synced), on by default.
    @AppStorage(FeedbackSettings.soundsKey) private var soundsOn = true
    @AppStorage(FeedbackSettings.hapticsKey) private var hapticsOn = true
    @Query private var rejected: [RejectedChange]
    @Query(filter: #Predicate<BodyMeasurement> { $0.kind == "weight" && $0.deletedAt == nil },
           sort: \BodyMeasurement.at, order: .reverse)
    private var weights: [BodyMeasurement]
    private var rejectedChanges: Int { rejected.count }

    var body: some View {
        NavigationStack {
            if let userId = app.auth.userId, let settings = try? UserSettings.current(userId: userId, in: context) {
                form(SettingsStore(context: context, userId: userId), settings)
            } else {
                ProgressView()
            }
        }
    }

    private func form(_ store: SettingsStore, _ s: UserSettings) -> some View {
        Form {
            Section("Units and profile") {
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
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About training status")
                    .accessibilityIdentifier("trainingStatusInfo")
                    .popover(isPresented: $showTrainingStatusInfo) {
                        Text(TrainingStatusInfo.text)
                            .font(.callout)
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
            Section("Health") {
                NavigationLink("Apple Health & heart rate") { HealthSettingsView(store: store, settings: s) }
                    .accessibilityIdentifier("healthSettings")
            }
            Section("Workout") {
                Stepper(value: bind(store, s, \.defaultRestS), in: 0...600, step: 15) {
                    LabeledContent("Default rest", value: UnitFormatter.duration(Double(s.defaultRestS)))
                }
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
                NavigationLink("Bands") { BandsView(store: store, settings: s, formatter: s.formatter) }
                NavigationLink("Equipment profiles") { EquipmentProfilesView(store: store) }
            }
            Section {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    LabeledContent("Notifications", value: NotificationSettingsView.summary(
                        prefs: s.notificationPrefs, permission: app.permissions.snapshot))
                }
                .accessibilityIdentifier("notificationSettings")
            }
            Section {
                Toggle("Sounds", isOn: Binding(get: { soundsOn }, set: { on in
                    soundsOn = on
                    SoundEffects.shared.isEnabled = on
                    app.feedbackSettingsChanged()   // pending rest-over and GTG prompts switch sound
                    if on { SoundEffects.shared.play(.setLogged) }
                }))
                .accessibilityIdentifier("soundsToggle")
                Toggle("Haptics", isOn: $hapticsOn)
                    .accessibilityIdentifier("hapticsToggle")
            } header: {
                Text("Sounds and haptics")
            } footer: {
                Text("On this iPhone only. Sounds play when you log a set, when rest is over and when you finish, follow "
                     + "the silent switch and mix with your music. Off, notifications use the iOS sound.")
            }
            ProteinSettingsSection(gPerKg: s.proteinGPerKg, bodyweightKg: weights.first?.value) { value in
                try? store.setProteinGPerKg(value)
                app.requestSync()
            }
            Section {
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
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                LabeledContent("Pending changes", value: "\(LocalStore.pendingChanges(context))")
                if rejectedChanges > 0 {
                    LabeledContent("Rejected by server", value: "\(rejectedChanges)")
                        .accessibilityIdentifier("rejectedChanges")
                }
            } header: {
                Text("Data")
            } footer: {
                if rejectedChanges > 0 {
                    Text("Refused changes stay on this iPhone. Edit one to retry.")
                }
            }
            Section("Claude") {
                NavigationLink {
                    APIKeysView(service: app.isUITesting ? UITestAPIKeysService() : LiveAPIKeysService(client: app.api))
                } label: {
                    Label("API keys", systemImage: "key")
                }
                .accessibilityIdentifier("apiKeys")
            }
            if let appleLink { AppleLinkSection(model: appleLink) }
            Section("About") {
                NavigationLink("Acknowledgements") { AcknowledgementsView() }
            }
            Section {
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            }
        }
        .navigationTitle("Settings")
        .toolbar { Button("Done") { dismiss() } }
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
            Section {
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
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                if let error = model.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Link Sign in with Apple")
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
        List(ids, id: \.self) { id in
            Button {
                selection = id
                dismiss()
            } label: {
                HStack { Text(id); Spacer(); if id == selection { Image(systemName: "checkmark") } }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Time zone")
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
        Form {
            Section("Bar") {
                LabeledContent("Bar (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $barKg, formatter: formatter)
                }
            }
            Section {
                ForEach(plates.indices, id: \.self) { i in
                    HStack {
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { plates[i].kg }, set: { plates[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.secondary)
                        Stepper("× \(plates[i].count)", value: $plates[i].count, in: 0...20)
                    }
                }
                .onDelete { plates.remove(atOffsets: $0) }
                Button("Add plate", systemImage: "plus") { plates.append(PlateSpec(kg: 0, count: 2)) }
            } header: {
                Text("Plates per side")
            }
        }
        .navigationTitle("Bar and plates")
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
        Form {
            Section {
                ForEach(bands.indices, id: \.self) { i in
                    HStack {
                        TextField("Colour", text: $bands[i].color)
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { bands[i].kg }, set: { bands[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.secondary)
                    }
                }
                .onDelete { bands.remove(atOffsets: $0) }
                Button("Add band", systemImage: "plus") { bands.append(BandSpec(color: "", kg: 0)) }
            } header: {
                Text("Assistance per band")
            }
        }
        .navigationTitle("Bands")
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
            ForEach(profiles) { p in
                Button {
                    editing = p
                } label: {
                    VStack(alignment: .leading) {
                        Text(p.name).font(.headline)
                        Text(EquipmentCatalog.describe(p.equipment)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .onDelete { idx in for i in idx { try? store.deleteProfile(profiles[i]) } }
            if profiles.isEmpty {
                Button("Add Gym, Home and Nothing") { try? store.addDefaultProfilesIfNone() }
            }
        }
        .navigationTitle("Equipment profiles")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(item: $editing) { p in EquipmentProfileEditor(store: store, profile: p) }
        .sheet(isPresented: $creating) { EquipmentProfileEditor(store: store, profile: nil) }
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
            Form {
                TextField("Name", text: $name)
                Section("Default on") {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Self.dayNames[d - 1], isOn: Binding(get: { weekdays.contains(d) },
                                                                  set: { if $0 { weekdays.insert(d) } else { weekdays.remove(d) } }))
                    }
                }
                Section("Equipment") {
                    ForEach(EquipmentCatalog.all, id: \.self) { e in
                        Toggle(EquipmentCatalog.title(e), isOn: Binding(get: { equipment.contains(e) },
                                                            set: { if $0 { equipment.insert(e) } else { equipment.remove(e) } }))
                    }
                }
            }
            .navigationTitle(profile == nil ? "New profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let profile {
                            try? store.updateProfile(profile, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                        } else if let p = try? store.addProfile(name: name, equipment: Array(equipment)) {
                            try? store.updateProfile(p, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Toolbar button that opens Settings; shown on Today and Train.
struct SettingsToolbarButton: View {
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("openSettings")
            .sheet(isPresented: $showing) { SettingsView() }
    }
}
