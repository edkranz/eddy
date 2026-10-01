import Foundation

/// One-line hint for the live workout, from TrainingState.exercises_next[].next_target.
enum NextTargetFormatter {
    static func text(_ t: TrainingState.NextTarget, weight: (Double) -> String) -> String? {
        switch t.action {
        case .increaseLoad, .addRep, .reduceAssist:
            guard let reps = t.reps, !reps.isEmpty else { return nil }
            return "Next: \(load(t, weight: weight)) · \(repsText(reps))"
        case .repeatSame:
            guard let reps = t.reps, !reps.isEmpty else { return nil }
            return "Next: \(load(t, weight: weight)) · \(repsText(reps)) at RIR \(t.rirTarget)"
        case .addHold:
            guard let holds = t.holdS, !holds.isEmpty else { return nil }
            return "Next: holds \(holds.map(NumberText.short).joined(separator: "/")) s"
        case .nextProgression:
            return "Next: move to the harder progression"
        case .unknown:
            return nil
        }
    }

    /// [6,6,6] → "3 × 6"; [9,8,8] → "9/8/8 reps"
    static func repsText(_ reps: [Int]) -> String {
        if let first = reps.first, reps.allSatisfy({ $0 == first }) { return "\(reps.count) × \(first)" }
        return reps.map(String.init).joined(separator: "/") + " reps"
    }

    static func load(_ t: TrainingState.NextTarget, weight: (Double) -> String) -> String {
        if let w = t.weightKg { return weight(w) }
        if let a = t.assistKg { return "assist \(weight(a))" }
        if let added = t.addedKg, added > 0 { return "BW + \(weight(added))" }
        return "bodyweight"
    }
}
