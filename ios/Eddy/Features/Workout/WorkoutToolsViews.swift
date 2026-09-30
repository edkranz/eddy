import SwiftData
import SwiftUI

/// Shows which plates to load per side for a target weight.
struct PlateCalculatorView: View {
    let settings: UserSettings?
    let formatter: UnitFormatter
    @State private var targetKg: Double?

    init(initialKg: Double?, settings: UserSettings?, formatter: UnitFormatter) {
        self.settings = settings
        self.formatter = formatter
        _targetKg = State(initialValue: initialKg)
    }

    var body: some View {
        let bar = settings?.barKg ?? 20
        let plates = settings?.plates ?? UserSettings.defaultPlates
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Target (\(formatter.weightUnit))") {
                        WeightField(label: formatter.weightUnit, kg: $targetKg, formatter: formatter)
                            .accessibilityIdentifier("plateTarget")
                    }
                    LabeledContent("Bar", value: formatter.format(kg: bar))
                }
                if let targetKg {
                    let load = PlateCalculator.load(targetKg: targetKg, barKg: bar, plates: plates)
                    Section("Each side") {
                        if load.perSide.isEmpty {
                            Text("Empty bar").foregroundStyle(.secondary)
                        } else {
                            Text(load.perSide.map { UnitFormatter.trim(formatter.displayWeight($0), maxFractionDigits: 2) }
                                .joined(separator: " + "))
                                .font(.title3.monospacedDigit())
                                .accessibilityIdentifier("platesPerSide")
                        }
                        LabeledContent("Total", value: formatter.format(kg: load.totalKg))
                        if !load.isExact {
                            Text(load.remainderKg > 0
                                 ? "\(formatter.format(kg: load.remainderKg)) short: not loadable with your plates."
                                 : "Target is below the bar.")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("Plate calculator")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Generates a warm-up ramp to the first working set and inserts it.
struct WarmupSheet: View {
    let session: WorkoutSession
    let wex: WorkoutExercise
    let previous: [SetSnapshot]
    let settings: UserSettings?
    let formatter: UnitFormatter
    @Environment(\.dismiss) private var dismiss
    @State private var workingKg: Double?

    init(session: WorkoutSession, wex: WorkoutExercise, previous: [SetSnapshot], settings: UserSettings?, formatter: UnitFormatter) {
        self.session = session
        self.wex = wex
        self.previous = previous
        self.settings = settings
        self.formatter = formatter
        let firstWorking = session.sets(for: wex).first { $0.setType != .warmup && $0.weightKg != nil }?.weightKg
        _workingKg = State(initialValue: firstWorking ?? previous.first { $0.type != .warmup }?.weightKg)
    }

    private var isBarbell: Bool {
        let equipment = session.exercise(for: wex)?.equipment ?? []
        return equipment.contains("barbell") || equipment.contains("ez_bar")
    }

    private var warmups: [WarmupSet] {
        guard let workingKg else { return [] }
        let plates = settings?.plates ?? UserSettings.defaultPlates
        return WarmupGenerator.generate(workingKg: workingKg, barKg: isBarbell ? (settings?.barKg ?? 20) : nil,
                                        incrementKg: isBarbell ? WarmupGenerator.barbellIncrement(plates: plates) : 2)
    }

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Working weight (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $workingKg, formatter: formatter)
                }
                Section("Warm-up") {
                    if warmups.isEmpty { Text("Enter a working weight").foregroundStyle(.secondary) }
                    ForEach(Array(warmups.enumerated()), id: \.offset) { _, w in
                        Text("\(formatter.format(kg: w.weightKg)) × \(w.reps)")
                    }
                }
            }
            .navigationTitle("Warm-up sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        try? session.insertWarmups(warmups, into: wex)
                        dismiss()
                    }
                    .disabled(warmups.isEmpty)
                }
            }
        }
    }
}

/// Substitutes from the server (or local muscle matching offline), plus the full library.
struct SwapExerciseView: View {
    let exerciseId: String
    let profileId: UUID?
    let onPick: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var items: [SubstituteDTO] = []
    @State private var offline = false
    @State private var loading = true
    @State private var browsing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if loading { ProgressView() }
                    ForEach(items, id: \.exerciseId) { s in
                        Button {
                            onPick(s.exerciseId)
                            dismiss()
                        } label: {
                            HStack {
                                Text(s.name)
                                Spacer()
                                Text("\(Int((s.score * 100).rounded()))%").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !loading && items.isEmpty { Text("No substitutes found").foregroundStyle(.secondary) }
                } header: {
                    Text(offline ? "Similar exercises (offline)" : "Substitutes")
                }
                Section {
                    Button("Browse library", systemImage: "books.vertical") { browsing = true }
                }
            }
            .navigationTitle("Swap exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let service = SubstitutesService(api: app.isUITesting ? nil : app.api, context: context)
                let result = await service.substitutes(for: exerciseId, profileId: profileId)
                items = result.items
                offline = result.offline
                loading = false
            }
            .sheet(isPresented: $browsing) {
                ExercisePickerView { e in
                    onPick(e.id)
                    dismiss()
                }
            }
        }
    }
}

/// Shown after Finish.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let formatter: UnitFormatter
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Duration", value: UnitFormatter.duration(summary.durationS))
                    LabeledContent("Exercises", value: "\(summary.exerciseCount)")
                    HStack {
                        Text("Sets")
                        Spacer()
                        Text("\(summary.completedSets)").foregroundStyle(.secondary).accessibilityIdentifier("summarySets")
                    }
                    LabeledContent("Volume", value: formatter.format(kg: summary.volumeKg))
                }
                if !summary.prs.isEmpty {
                    Section("Personal records") {
                        ForEach(summary.prs, id: \.exerciseId) { pr in
                            HStack {
                                Label(pr.exerciseName, systemImage: "trophy.fill")
                                Spacer()
                                Text("e1RM \(formatter.format(kg: pr.e1rmKg))")
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("pr-\(pr.exerciseId)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Workout complete")
            .toolbar {
                Button("Done", action: onDone).bold().accessibilityIdentifier("summaryDone")
            }
        }
    }
}
