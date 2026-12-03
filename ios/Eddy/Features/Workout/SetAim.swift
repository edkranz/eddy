import Foundation

/// A live set's targets, copied from the routine or plan set it came from (`TemplateSet`): what the set aims for.
/// Kept on `WorkoutSet` locally and never synced; the server keeps them in the routine's or plan's doc.
struct SetTargets: Equatable, Sendable {
    var repsMin: Int?
    var repsMax: Int?
    /// The coach's per-set aim inside the range (`reps_target`).
    var repsTarget: Int?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    var rir: Int?
    /// Plain bodyweight was chosen for this set: no added or assisted load, whatever the plan or last time had.
    var bodyweightOnly = false

    init(repsMin: Int? = nil, repsMax: Int? = nil, weightKg: Double? = nil, addedKg: Double? = nil,
         assistKg: Double? = nil, holdS: Double? = nil, durationS: Double? = nil, distanceM: Double? = nil,
         rir: Int? = nil, repsTarget: Int? = nil, bodyweightOnly: Bool = false) {
        self.repsMin = repsMin; self.repsMax = repsMax; self.repsTarget = repsTarget; self.bodyweightOnly = bodyweightOnly; self.weightKg = weightKg; self.addedKg = addedKg
        self.assistKg = assistKg; self.holdS = holdS; self.durationS = durationS; self.distanceM = distanceM
        self.rir = rir
    }

    init(_ t: TemplateSet) {
        self.init(repsMin: t.repsMin, repsMax: t.repsMax, weightKg: t.weightKg, addedKg: t.addedKg,
                  assistKg: t.assistKg, holdS: t.holdS, durationS: t.durationS, distanceM: t.distanceM,
                  rir: t.rirTarget, repsTarget: t.repsTarget)
    }

    /// The reps to aim for: the coach's per-set aim (`reps_target`, from `next_target.reps`), else the top of the
    /// range. Double progression climbs to the top of the range before the load goes up
    /// (docs/research/training-science.md, `backend/src/engine/progression.ts`), the engine projects a planned set the
    /// same way (`plan-sets.ts`), and the Live Activity's tick logs it (notifications spec §8.1).
    var reps: Int? { repsTarget ?? repsMax ?? repsMin }

    /// "8–10" for a range, "8" for a single count.
    var repsText: String? {
        switch (repsMin, repsMax) {
        case (let low?, let high?) where low < high: "\(low)–\(high)"
        default: reps.map(String.init)
        }
    }
}

/// What a set aims for, field by field (pure, `SetAimTests`): the plan's (or routine's) target, else last time's. The
/// set row's placeholders, the values a tick fills empty fields with, the hold timer's target and the Live Activity's
/// set line all read it. The Previous column keeps showing last time.
enum SetAim {
    /// The set as it would be logged now: each value typed in, else the target, else last time's (`previous`).
    /// Bodyweight load is one choice: a typed added or assisted load keeps the other empty, and an added target is
    /// never paired with last time's assist (or the other way round).
    static func resolve(_ logged: SetSnapshot, targets: SetTargets, previous: SetSnapshot?) -> SetSnapshot {
        var out = logged
        out.weightKg = logged.weightKg ?? targets.weightKg ?? previous?.weightKg
        if logged.addedKg == nil && logged.assistKg == nil {
            if targets.bodyweightOnly {
                out.addedKg = nil
                out.assistKg = nil
            } else if targets.addedKg != nil || targets.assistKg != nil {
                out.addedKg = targets.addedKg
                out.assistKg = targets.assistKg
            } else {
                out.addedKg = previous?.addedKg
                out.assistKg = previous?.assistKg
            }
        }
        out.reps = logged.reps ?? targets.reps ?? previous?.reps
        out.holdS = logged.holdS ?? positive(targets.holdS) ?? previous?.holdS
        out.durationS = logged.durationS ?? positive(targets.durationS) ?? previous?.durationS
        out.distanceM = logged.distanceM ?? targets.distanceM ?? previous?.distanceM
        return out
    }

    /// An empty reps field's placeholder: the count a tick would log (the set's aim), else last time's reps. The range
    /// is shown under the exercise's name instead (`rangeText`).
    static func repsPlaceholder(targets: SetTargets, previous: SetSnapshot?) -> String? {
        (targets.reps ?? previous?.reps).map(String.init)
    }

    /// "Range 8–10 reps" under a live exercise's name: its first working set's range, when it has one.
    /// Without one on the plan, the range stored on the exercise's own settings (`stored`) shows instead.
    static func rangeText(_ sets: [SetTargets], stored: (min: Int?, max: Int?)? = nil) -> String? {
        if let low = sets.first?.repsMin, let high = sets.first?.repsMax, low < high { return "Range \(low)–\(high) reps" }
        guard let stored, let low = stored.min ?? stored.max, let high = stored.max ?? stored.min else { return nil }
        return low == high ? "Range \(low) reps" : "Range \(min(low, high))–\(max(low, high)) reps"
    }

    /// 0 s is no target (a hold counts up instead).
    private static func positive(_ seconds: Double?) -> Double? {
        seconds.flatMap { $0 > 0 ? $0 : nil }
    }
}

extension WorkoutSet {
    /// The set's targets (local only, see `SetTargets`).
    var targets: SetTargets {
        get {
            SetTargets(repsMin: targetRepsMin, repsMax: targetRepsMax, weightKg: targetWeightKg, addedKg: targetAddedKg,
                       assistKg: targetAssistKg, holdS: targetHoldS, durationS: targetDurationS,
                       distanceM: targetDistanceM, rir: targetRir, repsTarget: targetReps,
                       bodyweightOnly: targetBodyweightOnly ?? false)
        }
        set {
            targetRepsMin = newValue.repsMin; targetRepsMax = newValue.repsMax; targetReps = newValue.repsTarget
            targetBodyweightOnly = newValue.bodyweightOnly ? true : nil
            targetWeightKg = newValue.weightKg
            targetAddedKg = newValue.addedKg; targetAssistKg = newValue.assistKg; targetHoldS = newValue.holdS
            targetDurationS = newValue.durationS; targetDistanceM = newValue.distanceM; targetRir = newValue.rir
        }
    }

    /// The set as it would be logged now (`SetAim.resolve`).
    func aim(previous: SetSnapshot?) -> SetSnapshot {
        SetAim.resolve(SetSnapshot(self), targets: targets, previous: previous)
    }
}
