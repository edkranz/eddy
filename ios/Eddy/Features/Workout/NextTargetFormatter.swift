import Foundation

/// One-line hint for the live workout, from TrainingState.exercises_next[].next_target.
enum NextTargetFormatter {
    static func text(_ t: TrainingState.NextTarget, units: UnitFormatter, showRIR: Bool = true) -> String? {
        switch t.action {
        case .increaseLoad, .addRep, .reduceAssist:
            // A loaded hold or carry steps its load with the holds restarting: "Next: 18 kg · holds 35/35/35 s".
            if (t.reps ?? []).isEmpty, let holds = t.holdS, !holds.isEmpty, t.weightKg != nil {
                return "Next: \(load(t, units: units)) · \(holdsText(holds))"
            }
            guard let reps = t.reps, !reps.isEmpty else { return nil }
            return "Next: \(load(t, units: units)) · \(repsText(reps))"
        case .repeatSame:
            if (t.reps ?? []).isEmpty, let holds = t.holdS, !holds.isEmpty, t.weightKg != nil {
                return "Next: \(load(t, units: units)) · \(holdsText(holds))"
            }
            guard let reps = t.reps, !reps.isEmpty else { return nil }
            return "Next: \(load(t, units: units)) · \(repsText(reps))" + (showRIR ? " at RIR \(t.rirTarget)" : "")
        case .addHold:
            guard let holds = t.holdS, !holds.isEmpty else { return nil }
            // A loaded hold carries its weight.
            return "Next: " + (t.weightKg.map { "\(units.format(kg: $0)) · " } ?? "") + holdsText(holds)
        case .nextProgression:
            return "Next: move to the harder progression"
        case .unknown:
            return nil
        }
    }

    /// [40,35,32] → "holds 40/35/32 s"
    static func holdsText(_ holds: [Double]) -> String {
        "holds \(holds.map { NumberText.short($0) }.joined(separator: "/")) s"
    }

    /// [6,6,6] → "3 × 6"; [9,8,8] → "9/8/8 reps"
    static func repsText(_ reps: [Int]) -> String {
        if let first = reps.first, reps.allSatisfy({ $0 == first }) { return "\(reps.count) × \(first)" }
        return reps.map(String.init).joined(separator: "/") + " reps"
    }

    /// The engine works in kg. A load it suggests (increase_load, reduce_assist) is shown on the user's
    /// plate grid (2.5 lb for imperial); a load the user already lifted (add_rep, repeat) is shown as logged.
    static func load(_ t: TrainingState.NextTarget, units: UnitFormatter) -> String {
        let suggested = t.action == .increaseLoad || t.action == .reduceAssist
        func show(_ kg: Double, roundUp: Bool) -> String {
            suggested ? units.formatTarget(kg: kg, roundUp: roundUp) : units.format(kg: kg)
        }
        // A percentage increase can be smaller than half a 2.5 lb step, so it rounds up; the fixed
        // 2.5 kg steps for added and assist weight (≈ 5.5 lb) round to the nearest step.
        if let w = t.weightKg { return show(w, roundUp: t.action == .increaseLoad) }
        if let a = t.assistKg { return "assist \(show(a, roundUp: false))" }
        if let added = t.addedKg, added > 0 { return "BW + \(show(added, roundUp: false))" }
        return "bodyweight"
    }
}
