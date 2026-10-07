import SwiftUI

/// The set table's columns (Grey Ledger §7.8): Set, Previous (flex), the inputs, RIR, Done.
enum SetTable {
    static let set: CGFloat = 32
    static let previous: CGFloat = 64
    static let field: CGFloat = 56
    static let rir: CGFloat = 34
    static let done: CGFloat = 44
    static let spacing: CGFloat = 6

    /// The input columns' headers for a tracking type ("KG", "REPS"…), in row order.
    static func inputHeaders(_ tracking: TrackingType, weightUnit: String, distanceUnit: String) -> [String] {
        switch tracking {
        case .weightReps, .repsPerSide: [weightUnit, "Reps"]
        case .bodyweightReps: ["Load", "Reps"]
        case .hold, .holdPerSide, .duration: ["Sec"]
        case .distanceDuration: [distanceUnit, "Sec"]
        }
    }
}

/// The set table's header row: SET  PREVIOUS  KG  REPS  RIR, in `micro` `ink2`.
struct SetTableHeader: View {
    let tracking: TrackingType
    let formatter: UnitFormatter
    var showRIR = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the rows wrap, so the column header would mislead.
        if !typeSize.isAccessibilitySize { header }
    }

    private var header: some View {
        HStack(spacing: SetTable.spacing) {
            Text("Set").frame(width: SetTable.set, alignment: .leading)
            Text("Previous").frame(minWidth: SetTable.previous, maxWidth: .infinity, alignment: .leading)
            ForEach(SetTable.inputHeaders(tracking, weightUnit: formatter.weightUnit,
                                          distanceUnit: formatter.system == .metric ? "km" : "mi"), id: \.self) { title in
                Text(title).frame(width: SetTable.field)
            }
            if showRIR { Text("RIR").frame(width: SetTable.rir) }
            Text("Done").frame(width: SetTable.done)
        }
        .eddyText(.micro)
        .foregroundStyle(.ink2)
        .lineLimit(1)
        .accessibilityHidden(true)
    }
}

/// One set: type menu, previous performance, inputs by tracking type, RIR, and the done checkbox. The current set (the
/// next to do) is an inverse row.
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
    /// The next set to do: the whole row is inverse (Grey Ledger §7.8).
    var isCurrent = false
    let onCompleted: () -> Void
    @Environment(\.eddyPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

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
        Group {
            // Accessibility text sizes: each set reflows to two lines (Grey Ledger §12).
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: SetTable.spacing) {
                        typeMenu
                        previousText
                    }
                    HStack(spacing: SetTable.spacing) {
                        inputs
                        if showRIR { rirMenu }
                        Spacer(minLength: 0)
                        doneButton
                    }
                }
            } else {
                HStack(spacing: SetTable.spacing) {
                    typeMenu
                    previousText
                    inputs
                    if showRIR { rirMenu }
                    doneButton
                }
            }
        }
        .eddyText(.data)
        .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
        .environment(\.eddyOnInverse, isCurrent)
        .listRowBackground(SupersetRowBackground(label: supersetLabel, fill: isCurrent ? palette.inverseBg : nil))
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
                .eddyText(.data)
                .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
                .frame(width: SetTable.set, height: EddyLayout.minTap, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Set \(label), \(set.setType.title)")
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
                .eddyText(.caption)
                .foregroundStyle(isCurrent ? palette.inverseFg.opacity(0.7) : palette.ink2)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(minWidth: SetTable.previous, maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("previous-\(idSuffix)")
    }

    @ViewBuilder
    private var inputs: some View {
        switch tracking {
        case .weightReps:
            weightInput(\.weightKg, id: "weight").frame(width: SetTable.field)
            repsInput.frame(width: SetTable.field)
        case .bodyweightReps:
            bodyweightLoad.frame(width: set.addedKg != nil || set.assistKg != nil ? SetTable.field + 24 : SetTable.field)
            repsInput.frame(width: SetTable.field)
        case .repsPerSide:
            weightInput(\.weightKg, id: "weight").frame(width: SetTable.field)
            repsInput.frame(width: SetTable.field)
        case .hold, .holdPerSide:
            secondsInput(\.holdS, id: "hold", placeholder: "sec").frame(width: SetTable.field)
        case .duration:
            secondsInput(\.durationS, id: "duration", placeholder: "sec").frame(width: SetTable.field)
        case .distanceDuration:
            NumericField(placeholder: formatter.system == .metric ? "km" : "mi",
                         initial: set.distanceM.map { UnitFormatter.trim($0 / distanceUnit, maxFractionDigits: 2) } ?? "") { text in
                stage { $0.distanceM = NumericField.parse(text).map { $0 * distanceUnit } }
            }
            .frame(width: SetTable.field)
            .accessibilityIdentifier("distance-\(idSuffix)")
            secondsInput(\.durationS, id: "duration", placeholder: "sec").frame(width: SetTable.field)
        }
    }

    private var distanceUnit: Double { formatter.system == .metric ? 1000 : 1609.344 }

    private func weightInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String) -> some View {
        NumericField(placeholder: Self.weightPlaceholder(previousKg: previous?[keyPath: snapshotPath(kp)], formatter: formatter,
                                                         dumbbellTotal: dumbbellTotal && kp == \WorkoutSet.weightKg),
                     initial: formatter.inputString(kg: set[keyPath: kp])) { text in
            stage { $0[keyPath: kp] = NumericField.parse(text).map(formatter.kg(fromInput:)) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    private var repsInput: some View {
        let placeholder = previous?.reps.map(String.init)
            ?? set.targetRepsMax.map { max in set.targetRepsMin.map { "\($0)-\(max)" } ?? "\(max)" }
            ?? "reps"
        return NumericField(placeholder: placeholder, initial: set.reps.map(String.init) ?? "", keyboard: .numberPad) { text in
            stage { $0.reps = NumericField.parse(text).map { Int($0) } }
        }
        .accessibilityIdentifier("reps-\(idSuffix)")
    }

    private func secondsInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String, placeholder: String) -> some View {
        NumericField(placeholder: placeholder, initial: set[keyPath: kp].map { UnitFormatter.trim($0) } ?? "", keyboard: .numberPad) { text in
            stage { $0[keyPath: kp] = NumericField.parse(text) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    /// Bodyweight, +added weight, or −assist (band picker from Settings).
    private var bodyweightLoad: some View {
        HStack(spacing: 2) {
            bodyweightMenu
            if set.addedKg != nil {
                weightInput(\.addedKg, id: "added")
            } else if set.assistKg != nil {
                weightInput(\.assistKg, id: "assist")
            }
        }
    }

    private var bodyweightMenu: some View {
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
                .eddyText(.caption, weight: .bold)
                .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
                .frame(minWidth: 22, minHeight: EddyLayout.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(set.addedKg != nil ? "Added weight" : set.assistKg != nil ? "Assisted" : "Bodyweight")
        .accessibilityIdentifier("bwLoad-\(idSuffix)")
    }

    private var rirMenu: some View {
        Menu {
            Button("Clear") { edit { $0.rir = nil } }
            ForEach(0...5, id: \.self) { r in
                Button(r == 5 ? "5+" : "\(r)") { edit { $0.rir = r } }
            }
        } label: {
            // RIR stays ink (Grey Ledger decision 2): a target is a placeholder, a logged value is data.
            Text(set.rir.map { $0 >= 5 ? "5+" : "\($0)" } ?? (set.targetRir.map { "@\($0)" } ?? "–"))
                .eddyText(set.rir == nil ? .caption : .data)
                .foregroundStyle(rirColor)
                .frame(width: SetTable.rir, height: EddyLayout.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("RIR")
        .accessibilityValue(set.rir.map { "\($0)" } ?? "not set")
        .accessibilityIdentifier("rir-\(idSuffix)")
    }

    private var rirColor: Color {
        if set.rir != nil { return isCurrent ? palette.inverseFg : palette.ink }
        return isCurrent ? palette.inverseFg.opacity(0.7) : palette.ink2
    }

    /// The green checkbox (Grey Ledger §7.3): ticking logs the set with the sound and haptic; unticking is silent.
    private var doneButton: some View {
        EddyCheckbox(isOn: set.isCompleted, onInverse: isCurrent, label: "Set \(label)") {
            if set.isCompleted {
                try? session.uncomplete(set)
            } else {
                try? session.complete(set, fallback: previous)
                SoundEffects.shared.play(.setLogged)
                onCompleted()
            }
        }
        .frame(width: SetTable.done)
        // A crisp tap when the set is ticked (Settings → Haptics); unticking stays quiet.
        .loggedHaptic(trigger: set.isCompleted) { old, new in !old && new }
        .accessibilityIdentifier("complete-\(idSuffix)")
    }

    // MARK: Helpers

    private func edit(_ change: (WorkoutSet) -> Void) {
        try? session.update(set, change)
    }

    /// A keystroke in one of the row's fields: staged, saved after a pause (`WorkoutSession.stage`).
    private func stage(_ change: (WorkoutSet) -> Void) {
        session.stage(set, change)
    }

    private func snapshotPath(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>) -> KeyPath<SetSnapshot, Double?> {
        if kp == \WorkoutSet.addedKg { return \.addedKg }
        if kp == \WorkoutSet.assistKg { return \.assistKg }
        return \.weightKg
    }
}
