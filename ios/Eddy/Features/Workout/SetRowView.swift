import SwiftUI

/// One set: type menu, previous performance, inputs by tracking type, RIR, done tick.
struct SetRowView: View {
    let set: WorkoutSet
    let label: String
    let tracking: TrackingType
    let previous: SetSnapshot?
    let formatter: UnitFormatter
    let bands: [BandSpec]
    /// "<exerciseIndex>-<setIndex>", used for accessibility identifiers in UI tests.
    let idSuffix: String
    let session: WorkoutSession
    /// Dumbbell exercises are logged as the total of both dumbbells; the empty weight field says "kg total".
    var dumbbellTotal: Bool = false
    /// The exercise's superset, drawn as a side bracket.
    var supersetLabel: String?
    /// Settings → "Log effort (RIR)". Off: no RIR picker and no "@N".
    var showRIR = false
    let onCompleted: () -> Void

    /// Same rule as the engine's load grid (backend/src/engine/progression.ts loadGrid): barbell wins.
    static func isDumbbellTotal(equipment: [String]?) -> Bool {
        guard let equipment else { return false }
        return equipment.contains("dumbbell") && !equipment.contains("barbell")
    }

    static func weightPlaceholder(previousKg: Double?, formatter: UnitFormatter, dumbbellTotal: Bool) -> String {
        if let previousKg { return formatter.inputString(kg: previousKg) }
        return dumbbellTotal ? "\(formatter.weightUnit) total" : formatter.weightUnit
    }

    var body: some View {
        HStack(spacing: 6) {
            typeMenu
            previousText
            inputs
            if showRIR { rirMenu }
            Spacer(minLength: 0)
            doneButton
        }
        .font(.subheadline)
        .listRowBackground(SupersetRowBackground(label: supersetLabel, fill: set.isCompleted ? Color.green.opacity(0.15) : nil))
    }

    // MARK: Pieces

    private var typeMenu: some View {
        Menu {
            Picker("Type", selection: Binding(get: { set.setType }, set: { t in edit { $0.setType = t } })) {
                ForEach(SetType.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Side", selection: Binding(get: { set.setSide }, set: { side in edit { $0.setSide = side } })) {
                Text("Both").tag(SetSide?.none)
                Text("Left").tag(SetSide?.some(.left))
                Text("Right").tag(SetSide?.some(.right))
            }
            Toggle("Max test", isOn: Binding(get: { set.isMaxTest }, set: { v in edit { $0.isMaxTest = v } }))
        } label: {
            Text(label + (set.setSide.map { $0 == .left ? "L" : "R" } ?? ""))
                .font(.subheadline.bold())
                .frame(width: 30, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("setType-\(idSuffix)")
    }

    private var previousText: some View {
        Button {
            guard let p = previous else { return }
            edit {
                $0.weightKg = p.weightKg; $0.addedKg = p.addedKg; $0.assistKg = p.assistKg; $0.reps = p.reps
                $0.holdS = p.holdS; $0.durationS = p.durationS; $0.distanceM = p.distanceM
            }
        } label: {
            Text(previous.map { PreviousPerformance.describe($0, tracking: tracking, formatter: formatter, showRIR: showRIR) } ?? "–")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(width: 76, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("previous-\(idSuffix)")
    }

    @ViewBuilder
    private var inputs: some View {
        switch tracking {
        case .weightReps:
            weightInput(\.weightKg, id: "weight")
            repsInput
        case .bodyweightReps:
            bodyweightLoad
            repsInput
        case .repsPerSide:
            weightInput(\.weightKg, id: "weight")
            repsInput
        case .hold, .holdPerSide:
            secondsInput(\.holdS, id: "hold", placeholder: "sec")
        case .duration:
            secondsInput(\.durationS, id: "duration", placeholder: "sec")
        case .distanceDuration:
            NumericField(placeholder: formatter.system == .metric ? "km" : "mi",
                         initial: set.distanceM.map { UnitFormatter.trim($0 / distanceUnit, maxFractionDigits: 2) } ?? "") { text in
                edit { $0.distanceM = NumericField.parse(text).map { $0 * distanceUnit } }
            }
            .accessibilityIdentifier("distance-\(idSuffix)")
            secondsInput(\.durationS, id: "duration", placeholder: "sec")
        }
    }

    private var distanceUnit: Double { formatter.system == .metric ? 1000 : 1609.344 }

    private func weightInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String) -> some View {
        NumericField(placeholder: Self.weightPlaceholder(previousKg: previous?[keyPath: snapshotPath(kp)], formatter: formatter,
                                                         dumbbellTotal: dumbbellTotal && kp == \WorkoutSet.weightKg),
                     initial: formatter.inputString(kg: set[keyPath: kp])) { text in
            edit { $0[keyPath: kp] = NumericField.parse(text).map(formatter.kg(fromInput:)) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    private var repsInput: some View {
        let placeholder = previous?.reps.map(String.init)
            ?? set.targetRepsMax.map { max in set.targetRepsMin.map { "\($0)-\(max)" } ?? "\(max)" }
            ?? "reps"
        return NumericField(placeholder: placeholder, initial: set.reps.map(String.init) ?? "", keyboard: .numberPad) { text in
            edit { $0.reps = NumericField.parse(text).map { Int($0) } }
        }
        .accessibilityIdentifier("reps-\(idSuffix)")
    }

    private func secondsInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String, placeholder: String) -> some View {
        NumericField(placeholder: placeholder, initial: set[keyPath: kp].map { UnitFormatter.trim($0) } ?? "", keyboard: .numberPad) { text in
            edit { $0[keyPath: kp] = NumericField.parse(text) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    /// Bodyweight, +added weight, or −assist (band picker from Settings).
    @ViewBuilder
    private var bodyweightLoad: some View {
        Menu {
            Button("Bodyweight") { edit { $0.addedKg = nil; $0.assistKg = nil } }
            Button("Added weight") { edit { $0.addedKg = $0.addedKg ?? 0; $0.assistKg = nil } }
            Section("Assist band") {
                ForEach(bands, id: \.self) { band in
                    Button("\(band.color.capitalized) (−\(formatter.format(kg: band.kg)))") {
                        edit { $0.assistKg = band.kg; $0.addedKg = nil }
                    }
                }
                Button("Custom assist") { edit { $0.assistKg = $0.assistKg ?? 0; $0.addedKg = nil } }
            }
        } label: {
            Text(set.addedKg != nil ? "+" : set.assistKg != nil ? "−" : "BW")
                .frame(width: 28, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("bwLoad-\(idSuffix)")
        if set.addedKg != nil {
            weightInput(\.addedKg, id: "added")
        } else if set.assistKg != nil {
            weightInput(\.assistKg, id: "assist")
        }
    }

    private var rirMenu: some View {
        Menu {
            Button("Clear") { edit { $0.rir = nil } }
            ForEach(0...5, id: \.self) { r in
                Button(r == 5 ? "5+" : "\(r)") { edit { $0.rir = r } }
            }
        } label: {
            Text(set.rir.map { $0 >= 5 ? "5+" : "\($0)" } ?? (set.targetRir.map { "@\($0)" } ?? "RIR"))
                .foregroundStyle(set.rir == nil ? .secondary : .primary)
                .frame(width: 36, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("rir-\(idSuffix)")
    }

    private var doneButton: some View {
        Button {
            if set.isCompleted {
                try? session.uncomplete(set)
            } else {
                try? session.complete(set, fallback: previous)
                SoundEffects.shared.play(.setLogged)
                onCompleted()
            }
        } label: {
            Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(set.isCompleted ? .green : .secondary)
        }
        .buttonStyle(.plain)
        // A crisp tap when the set is ticked (Settings → Haptics); unticking stays quiet.
        .loggedHaptic(trigger: set.isCompleted) { old, new in !old && new }
        .accessibilityIdentifier("complete-\(idSuffix)")
    }

    // MARK: Helpers

    private func edit(_ change: (WorkoutSet) -> Void) {
        try? session.update(set, change)
    }

    private func snapshotPath(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>) -> KeyPath<SetSnapshot, Double?> {
        if kp == \WorkoutSet.addedKg { return \.addedKg }
        if kp == \WorkoutSet.assistKg { return \.assistKg }
        return \.weightKg
    }
}
