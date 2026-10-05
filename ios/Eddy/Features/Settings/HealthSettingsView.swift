import SwiftUI

/// Settings › Apple Health: connection, import status and the heart-rate parameters the engine uses for runs (M6).
struct HealthSettingsView: View {
    @Environment(AppModel.self) private var app
    let store: SettingsStore
    let settings: UserSettings
    @AppStorage(HealthDefaults.useHealthRestingHR) private var useHealthRestingHR = true
    #if DEBUG
    @AppStorage(HealthDefaults.debugIncludeOwnSource) private var debugIncludeOwnSource = false
    @State private var debugMessage: String?
    #endif

    var body: some View {
        Form {
            connectionSection
            heartRateSection
            #if DEBUG
            debugSection
            #endif
        }
        .navigationTitle("Apple Health")
    }

    private var connectionSection: some View {
        let health = app.health!
        return Section {
            if !health.isAvailable {
                Text("Apple Health isn't available on this device.")
            } else if !health.hasRequestedAuthorization {
                Button { Task { await health.requestAuthorization() } } label: {
                    HStack {
                        Text("Connect Apple Health")
                        Spacer()
                        if health.isAuthorizing { ProgressView() }
                    }
                }
                .disabled(health.isAuthorizing)
                .accessibilityIdentifier("connectHealth")
            } else {
                LabeledContent("Status", value: "Connected")
                    .accessibilityIdentifier("healthConnected")
                Button { Task { await health.importAndSync() } } label: {
                    HStack {
                        Text(health.isRunning ? "Importing…" : "Import now")
                        Spacer()
                        if health.isRunning { ProgressView() }
                    }
                }
                .disabled(health.isRunning)
                .accessibilityIdentifier("importHealth")
                if let last = health.lastImportAt {
                    LabeledContent("Last import", value: last.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if let error = health.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Connection")
        } footer: {
            Text("Manage access in Health › Profile › Apps › Eddy.")
        }
    }

    private var heartRateSection: some View {
        Section {
            Toggle("Resting HR from Health", isOn: $useHealthRestingHR)
            LabeledContent("Resting HR") {
                TextField("bpm", value: bind(\.hrRest, HRParams.plausibleRest), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .disabled(useHealthRestingHR)
            }
            LabeledContent("Max HR") {
                TextField(HRParams.estimatedMaxPrompt(birthYear: settings.birthYear),
                          value: bind(\.hrMax, HRParams.plausibleMax), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Birth year") {
                TextField("Year", value: bind(\.birthYear, { HRParams.plausibleBirthYear($0) }), format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            Picker("Sex", selection: bind(\.sex, { $0 })) {
                Text("Not set").tag(String?.none)
                Text("Male").tag(String?.some("male"))
                Text("Female").tag(String?.some("female"))
            }
        } header: {
            Text("Heart rate")
        } footer: {
            Text("Eddy scores runs and rides from your average heart rate, using resting HR, max HR and sex. Leave Max HR empty to use 208 − 0.7 × age.")
        }
    }

    /// Writes through SettingsStore (touch + save) only when the cleaned value changes.
    private func bind<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<UserSettings, T?>, _ clean: @escaping (T?) -> T?) -> Binding<T?> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                let value = clean(newValue)
                guard settings[keyPath: keyPath] != value else { return }
                try? store.update { $0[keyPath: keyPath] = value }
            }
        )
    }

    #if DEBUG
    private var debugSection: some View {
        Section("Debug") {
            Toggle("Import Eddy's own workouts", isOn: $debugIncludeOwnSource)
            Button("Write sample run to Health") {
                Task {
                    do {
                        try await HealthKitService.shared.saveDebugSampleRun()
                        debugMessage = "Sample run saved. Tap Import now."
                    } catch {
                        debugMessage = error.localizedDescription
                    }
                }
            }
            if let debugMessage {
                Text(debugMessage).font(.footnote)
            }
        }
    }
    #endif
}
