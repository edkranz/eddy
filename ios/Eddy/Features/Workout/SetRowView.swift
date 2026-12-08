import SwiftUI

/// The set table's columns (Grey Ledger §7.8): Set, Previous (flex), the inputs, RIR, Done. At the default text size the
/// widest row (bodyweight with added load, RIR on) is 328 pt, inside a 375 pt phone's 335; a weighted carry (Set,
/// Previous, kg, distance, time, Done) is 326 pt and has no RIR column, and a hold with kg and RIR is 334 pt with its
/// Previous at 52 pt. A `data` figure is 10.2 pt wide, so a 52 pt field holds "102.5".
enum SetTable {
    static let set: CGFloat = 32
    static let previous: CGFloat = 64
    static let field: CGFloat = 52
    /// The BW / + / − menu before an added or assisted load.
    static let loadMenu: CGFloat = 22
    static let rir: CGFloat = 30
    /// The hold timer's start/stop key on a timed set.
    static let timer: CGFloat = 36
    static let done: CGFloat = 44
    static let spacing: CGFloat = 6

    /// The input columns' headers for a tracking type ("KG", "REPS"…), in row order. `showsWeight`: the optional kg
    /// column of a hold, timed or carry set (`showsWeight(tracking:exerciseEquipment:target:previous:)`).
    static func inputHeaders(_ tracking: TrackingType, weightUnit: String, distanceUnit: String,
                             showsWeight: Bool = false) -> [String] {
        let weight = showsWeight ? [weightUnit] : []
        switch tracking {
        case .weightReps, .repsPerSide: return [weightUnit, "Reps"]
        case .bodyweightReps: return ["Load", "Reps"]
        case .hold, .holdPerSide, .duration: return weight + ["Sec"]
        case .distanceDuration: return weight + [distanceUnit, "Sec"]
        }
    }

    /// The equipment that carries a load, as the engine reads it (`LOAD_EQUIPMENT` in backend/src/engine/progression.ts).
    /// A pull-up bar or rings are not a load.
    static let loadEquipment: Set<String> = [
        "barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "trap_bar", "landmine", "sled",
    ]

    /// Whether a set row has a kg field (spec §8). Always for weighted reps. For hold, hold-per-side and carry
    /// (distance + time) sets, which the server accepts a weight on, only when the exercise has load equipment, the
    /// set's target has a weight, or the previous set had one, so a bodyweight plank or a dead hang stays a single
    /// seconds field. Timed `duration` sets follow the same rule (a suitcase carry for time with a dumbbell), except
    /// that a machine alone (rower, bike) is not a load. Bodyweight reps have their own load menu.
    static func showsWeight(tracking: TrackingType, exerciseEquipment: [String], target: SetTargets?,
                            previous: SetSnapshot?) -> Bool {
        switch tracking {
        case .weightReps, .repsPerSide: return true
        case .bodyweightReps: return false
        case .duration:
            return exerciseEquipment.contains(where: { $0 != "machine" && loadEquipment.contains($0) })
                || (target?.weightKg ?? 0) > 0 || (previous?.weightKg ?? 0) > 0
        case .hold, .holdPerSide, .distanceDuration:
            return exerciseEquipment.contains(where: loadEquipment.contains)
                || (target?.weightKg ?? 0) > 0 || (previous?.weightKg ?? 0) > 0
        }
    }

    /// Whether the RIR column shows (Settings → "Log effort (RIR)"). A carry with a kg field has Set, Previous, kg,
    /// distance, time and Done already, 362 pt with RIR against a 375 pt phone's 335, so its RIR goes.
    static func showsRIR(_ tracking: TrackingType, showsWeight: Bool, setting: Bool) -> Bool {
        setting && !(tracking == .distanceDuration && showsWeight)
    }

    /// The Previous column's least width. A hold row with both a kg field and RIR gives up some of it, so the row still
    /// fits a 375 pt phone's 335. Everything else keeps `previous`.
    static func previousMin(_ tracking: TrackingType, showsWeight: Bool, showRIR: Bool) -> CGFloat {
        switch tracking {
        case .hold, .holdPerSide, .duration: showsWeight && showRIR ? 52 : previous
        default: previous
        }
    }
}

/// The set table's header row: SET  PREVIOUS  KG  REPS  RIR, in `micro` `ink2`.
struct SetTableHeader: View {
    let tracking: TrackingType
    let formatter: UnitFormatter
    var showRIR = false
    /// The exercise's timed and carry sets have a kg field (`SetTable.showsWeight`).
    var showsWeight = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the rows wrap, so the column header would mislead.
        if !typeSize.isAccessibilitySize { header }
    }

    private var rirShown: Bool { SetTable.showsRIR(tracking, showsWeight: showsWeight, setting: showRIR) }

    /// Timed sets carry the hold timer's key before Done.
    private var showsTimer: Bool { HoldPlan.isTimed(tracking) }

    private var header: some View {
        HStack(spacing: SetTable.spacing) {
            Text("Set").frame(width: SetTable.set, alignment: .leading)
            Text("Previous").frame(minWidth: SetTable.previousMin(tracking, showsWeight: showsWeight, showRIR: rirShown), maxWidth: .infinity,
                                   alignment: .leading)
            ForEach(SetTable.inputHeaders(tracking, weightUnit: formatter.weightUnit,
                                          distanceUnit: formatter.system == .metric ? "km" : "mi",
                                          showsWeight: showsWeight), id: \.self) { title in
                Text(title).frame(width: SetTable.field)
            }
            if rirShown { Text("RIR").frame(width: SetTable.rir) }
            if showsTimer { Text("Time").frame(width: SetTable.timer) }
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
    /// The exercise's superset: the row's card sits on the superset's tray.
    var supersetLabel: String?
    /// Hold and carry sets: a kg field comes before the seconds (`SetTable.showsWeight`, decided per exercise so
    /// its rows line up under the header).
    var showsWeight = false
    /// Settings → "Log effort (RIR)". Off: no RIR picker and no "@N".
    var showRIR = false
    /// The next set to do: the whole row is inverse (Grey Ledger §7.8).
    var isCurrent = false
    /// Timed sets: the live workout's hold timer (its key starts or stops this set's hold).
    var holdTimer: HoldTimerController?
    var onStartHold: (() -> Void)?
    let onCompleted: () -> Void
    @Environment(\.eddyPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Same rule as the engine's load grid (backend/src/engine/progression.ts loadGrid): barbell wins.
    static func isDumbbellTotal(equipment: [String]?) -> Bool {
        guard let equipment else { return false }
        return equipment.contains("dumbbell") && !equipment.contains("barbell")
    }

    private var rirShown: Bool { SetTable.showsRIR(tracking, showsWeight: showsWeight, setting: showRIR) }

    /// An empty load field's placeholder: the set's aim (the plan's load, else last time's, `SetAim`), else the unit.
    static func weightPlaceholder(aimKg: Double?, formatter: UnitFormatter, dumbbellTotal: Bool) -> String {
        if let aimKg { return formatter.inputString(kg: aimKg) }
        return dumbbellTotal ? "\(formatter.weightUnit) total" : formatter.weightUnit
    }

    var body: some View {
        Group {
            // Accessibility text sizes: each set reflows to two lines (Grey Ledger §12).
            // The second line's columns grow with the text instead of clipping it.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: SetTable.spacing) {
                        typeMenu
                        previousText
                        holdKey
                        doneButton
                    }
                    HStack(spacing: SetTable.spacing) {
                        inputs
                        if rirShown { rirMenu }
                    }
                }
            } else {
                HStack(spacing: SetTable.spacing) {
                    typeMenu
                    previousText
                    inputs
                    if rirShown { rirMenu }
                    holdKey
                    doneButton
                }
            }
        }
        .eddyText(.data)
        .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
        .environment(\.eddyOnInverse, isCurrent)
        // The row is a middle piece of the exercise's card (on its superset's tray); the current set is an inset
        // inverse block.
        .listRowBackground(EddyCardPiece(position: .middle, tray: supersetLabel == nil ? nil : .middle,
                                         fill: isCurrent ? palette.inverseBg : nil))
        // Separators stop inside the card on both sides.
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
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
                .setColumn(SetTable.set, alignment: .leading)
                .frame(minHeight: EddyLayout.minTap)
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
            Text(previous.map { PreviousPerformance.describe($0, tracking: tracking, formatter: formatter, showRIR: rirShown) } ?? "–")
                .eddyText(.caption)
                .foregroundStyle(isCurrent ? palette.inverseFg.opacity(0.7) : palette.ink2)
                // At accessibility sizes the line has room to wrap instead of cutting "24 kg · 0.04 km · 30 s" short.
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.7)
                .frame(minWidth: SetTable.previousMin(tracking, showsWeight: showsWeight, showRIR: rirShown), maxWidth: .infinity,
                       alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("previous-\(idSuffix)")
    }

    @ViewBuilder
    private var inputs: some View {
        switch tracking {
        case .weightReps:
            weightInput(\.weightKg, id: "weight").setColumn(SetTable.field)
            repsInput.setColumn(SetTable.field)
        case .bodyweightReps:
            bodyweightLoad.setColumn(isLoadedBodyweight ? SetTable.loadMenu + 2 + SetTable.field : SetTable.field)
            repsInput.setColumn(SetTable.field)
        case .repsPerSide:
            weightInput(\.weightKg, id: "weight").setColumn(SetTable.field)
            repsInput.setColumn(SetTable.field)
        case .hold, .holdPerSide:
            if showsWeight { weightInput(\.weightKg, id: "weight").setColumn(SetTable.field) }
            secondsInput(\.holdS, id: "hold", aim: aim.holdS).setColumn(SetTable.field)
        case .duration:
            if showsWeight { weightInput(\.weightKg, id: "weight").setColumn(SetTable.field) }
            secondsInput(\.durationS, id: "duration", aim: aim.durationS).setColumn(SetTable.field)
        case .distanceDuration:
            if showsWeight { weightInput(\.weightKg, id: "weight").setColumn(SetTable.field) }
            NumericField(placeholder: aim.distanceM.map { NumberText.short($0 / distanceUnit, maxFractionDigits: 2) }
                            ?? (formatter.system == .metric ? "km" : "mi"),
                         initial: set.distanceM.map { NumberText.short($0 / distanceUnit, maxFractionDigits: 2) } ?? "") { text in
                stage { $0.distanceM = NumericField.parse(text).map { $0 * distanceUnit } }
            }
            .setColumn(SetTable.field)
            .accessibilityIdentifier("distance-\(idSuffix)")
            secondsInput(\.durationS, id: "duration", aim: aim.durationS).setColumn(SetTable.field)
        }
    }

    /// What the set aims for (`SetAim`): an empty field's placeholder, and what the tick logs into it.
    private var aim: SetSnapshot { self.set.aim(previous: previous) }

    private var distanceUnit: Double { formatter.system == .metric ? 1000 : 1609.344 }

    private func weightInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String) -> some View {
        NumericField(placeholder: Self.weightPlaceholder(aimKg: aim[keyPath: snapshotPath(kp)], formatter: formatter,
                                                         dumbbellTotal: dumbbellTotal && kp == \WorkoutSet.weightKg),
                     initial: formatter.inputString(kg: set[keyPath: kp])) { text in
            stage { $0[keyPath: kp] = NumericField.parse(text).map(formatter.kg(fromInput:)) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    private var repsInput: some View {
        let placeholder = SetAim.repsPlaceholder(targets: set.targets, previous: previous) ?? "reps"
        return NumericField(placeholder: placeholder, initial: set.reps.map(String.init) ?? "", keyboard: .numberPad) { text in
            stage { $0.reps = NumericField.parse(text).flatMap(Int.init(safely:)) }
        }
        .accessibilityIdentifier("reps-\(idSuffix)")
    }

    private func secondsInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String, aim: Double?) -> some View {
        NumericField(placeholder: aim.map { NumberText.short($0, maxFractionDigits: 1) } ?? "sec",
                     initial: set[keyPath: kp].map { NumberText.short($0, maxFractionDigits: 1) } ?? "", keyboard: .numberPad) { text in
            stage { $0[keyPath: kp] = NumericField.parse(text) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    /// The bodyweight load the tick would log: the one typed in, else the plan's, else last time's (an added or assisted
    /// aim shows its field with the aim as placeholder), so the menu never says BW while a tick logs a load.
    private var bodyweightAim: SetSnapshot { aim }
    private var isLoadedBodyweight: Bool { bodyweightAim.addedKg != nil || bodyweightAim.assistKg != nil }

    /// Bodyweight, +added weight, or −assist (band picker from Settings).
    private var bodyweightLoad: some View {
        HStack(spacing: 2) {
            bodyweightMenu
            if bodyweightAim.addedKg != nil {
                weightInput(\.addedKg, id: "added")
            } else if bodyweightAim.assistKg != nil {
                weightInput(\.assistKg, id: "assist")
            }
        }
    }

    /// A choice here overrides the plan's load: the other kind's target goes, and plain bodyweight drops both.
    private var bodyweightMenu: some View {
        let aim = bodyweightAim
        return Menu {
            Button("Bodyweight") {
                edit {
                    $0.addedKg = nil; $0.assistKg = nil; $0.targetAddedKg = nil; $0.targetAssistKg = nil
                    $0.targetBodyweightOnly = true
                }
            }
            Button("Added weight") {
                edit {
                    if aim.addedKg == nil { $0.addedKg = 0 }   // opens the field; last time's assist no longer applies
                    $0.assistKg = nil; $0.targetAssistKg = nil; $0.targetBodyweightOnly = nil
                }
            }
            Section("Assist band") {
                ForEach(bands, id: \.self) { band in
                    Button("\(band.color.capitalized) (−\(formatter.format(kg: band.kg)))") {
                        edit { $0.assistKg = band.kg; $0.addedKg = nil; $0.targetAddedKg = nil; $0.targetBodyweightOnly = nil }
                    }
                }
                Button("Custom assist") {
                    edit {
                        if aim.assistKg == nil { $0.assistKg = 0 }
                        $0.addedKg = nil; $0.targetAddedKg = nil; $0.targetBodyweightOnly = nil
                    }
                }
            }
        } label: {
            Text(bodyweightAim.addedKg != nil ? "+" : bodyweightAim.assistKg != nil ? "−" : "BW")
                .eddyText(.caption, weight: .bold)
                .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
                .frame(minWidth: SetTable.loadMenu, minHeight: EddyLayout.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(bodyweightAim.addedKg != nil ? "Added weight" : bodyweightAim.assistKg != nil ? "Assisted" : "Bodyweight")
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
                .setColumn(SetTable.rir, flexible: false)
                .frame(minHeight: EddyLayout.minTap)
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

    /// This set's hold runs (or the hold is counting down or switching to it).
    private var isHolding: Bool { holdTimer?.state.currentSetId == set.id }

    /// Timed sets: ▶ starts the hold (`HoldTimerPanel` counts it down under the row), ■ stops it. Another set's
    /// running hold leaves the key off; a ticked set has none.
    @ViewBuilder
    private var holdKey: some View {
        if let holdTimer, HoldPlan.isTimed(tracking) {
            Group {
                if set.isCompleted && !isHolding {
                    Color.clear
                } else {
                    // Counting down or switching sides to this set: ▶ starts it now.
                    let phase = isHolding ? holdTimer.state.phase : nil
                    let counting = if case .countdown = phase { true } else { false }
                    let switching = if case .switching = phase { true } else { false }
                    Button {
                        if counting || switching { holdTimer.startNext() } else if isHolding { holdTimer.stop() } else { onStartHold?() }
                    } label: {
                        Image(systemName: isHolding && !counting && !switching ? "stop.fill" : "play.fill")
                            .font(.eddy(.caption))
                            .frame(width: SetTable.timer, height: EddyLayout.minTap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isCurrent ? palette.inverseFg : palette.ink)
                    .disabled(!isHolding && holdTimer.isActive)
                    .opacity(!isHolding && holdTimer.isActive ? 0.3 : 1)
                    .accessibilityLabel(counting ? "Start hold now" : switching ? "Start the other side"
                                        : isHolding ? "Stop hold" : "Start hold")
                    .accessibilityIdentifier("hold-\(idSuffix)")
                }
            }
            .frame(width: SetTable.timer)
        }
    }

    /// The green checkbox (Grey Ledger §7.3): ticking logs the set with the sound and haptic; unticking is silent.
    /// While the set's hold runs, the tick stops it (the hold logs the time so far and starts the rest); while the
    /// hold counts down or switches sides to it, the tick is the set's own.
    private var doneButton: some View {
        EddyCheckbox(isOn: set.isCompleted, onInverse: isCurrent, label: "Set \(label)") {
            if let holdTimer, holdTimer.setTicked(set.id) {
                // The hold stopped and logged the time so far (switching sides to this set, the hold just went).
            } else if set.isCompleted {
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

/// A set table column: a fixed width at the standard text sizes. At accessibility sizes the row wraps (`SetRowView`) and
/// the column is at least that wide, growing with its text (and, when `flexible`, sharing the line's spare width).
private struct SetColumn: ViewModifier {
    let width: CGFloat
    var flexible = true
    var alignment: Alignment = .center
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.frame(minWidth: width, maxWidth: flexible ? .infinity : nil, alignment: alignment)
                .fixedSize(horizontal: !flexible, vertical: false)
        } else {
            content.frame(width: width, alignment: alignment)
        }
    }
}

private extension View {
    func setColumn(_ width: CGFloat, flexible: Bool = true, alignment: Alignment = .center) -> some View {
        modifier(SetColumn(width: width, flexible: flexible, alignment: alignment))
    }
}
