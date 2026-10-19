import Foundation

/// Mirror of the backend `Criterion` (backend/src/shared/skills.ts). Stored as JSON in `SkillStep.criterionData`.
struct SkillCriterion: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case reps, hold, negatives, measurement
        case selfAssessed = "self_assessed"
    }

    var type: Kind
    var sets: Int?
    var target: Double?
    var maxRir: Int?
    var perSide: Bool?
    var addedLoadBwPct: Double?
    var eccentricS: Double?
    var metric: String?
    var unit: String?
    var comparator: String?
    var selfDescription: String?
    /// Other exercises whose sets also count for the step (spec §13 K2).
    var altExerciseIds: [String]?

    enum CodingKeys: String, CodingKey {
        case type, sets, target, metric, unit, comparator
        case maxRir = "max_rir"
        case perSide = "per_side"
        case addedLoadBwPct = "added_load_bw_pct"
        case eccentricS = "eccentric_s"
        case selfDescription = "description"
        case altExerciseIds = "alt_exercise_ids"
    }

    /// The exercises whose sets count for a step: its own and the alternates (the backend's `stepExerciseIds`).
    static func countingExerciseIds(exerciseId: String?, criterion: SkillCriterion?) -> Set<String> {
        var ids = Set(criterion?.altExerciseIds ?? [])
        if let exerciseId { ids.insert(exerciseId) }
        return ids
    }

    /// Same wording as the backend `criterionLabel`, except measurement labels start with a capital.
    var displayText: String {
        let n = { (v: Double) in NumberText.short(v, maxFractionDigits: 1) }
        switch type {
        case .reps:
            var s = "\(sets ?? 1) × \(n(target ?? 0))"
            if perSide == true { s += " per side" }
            if let pct = addedLoadBwPct { s += " at +\(n(pct))% BW" }
            if let rir = maxRir { s += " (RIR ≤ \(rir))" }
            return s
        case .hold:
            return "\(sets ?? 1) × \(n(target ?? 0)) s" + (perSide == true ? " per side" : "")
        case .negatives:
            return "\(sets ?? 1) × \(n(target ?? 0)) negatives (\(n(eccentricS ?? 0)) s down)" + (perSide == true ? " per side" : "")
        case .measurement:
            let symbol = comparator == "lte" ? "≤" : "≥"
            return "\(Self.metricLabel(metric ?? "")) \(symbol) \(Self.format(target ?? 0, unit: unit ?? ""))"
        case .selfAssessed:
            return selfDescription ?? "Self-assessed"
        }
    }

    /// "12.5 s", "45°": one decimal (`NumberText.short`).
    static func format(_ value: Double, unit: String) -> String {
        let number = NumberText.short(value, maxFractionDigits: 1)
        return unit == "deg" ? "\(number)°" : "\(number) \(unit)"
    }

    static func unitLabel(_ unit: String) -> String {
        unit == "deg" ? "°" : unit
    }

    static func metricLabel(_ metric: String) -> String {
        let spaced = metric.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    /// How to take each measurement; shown in the log sheet.
    static let metricHints: [String: String] = [
        "fingertip_to_floor": "Stand with straight knees and fold. Positive = fingertips above the floor, negative = below it (stand on a step).",
        "hip_to_floor": "Lowest point of the hips to the floor, hips square.",
        "straddle_angle": "Angle between the legs in a wide straddle.",
        "pubis_to_floor": "Pubic bone to the floor in a middle split.",
        "chest_to_floor": "Chest to the floor while folding forward in a seated straddle, knees straight.",
        "hand_to_heel": "Fingertips to heels while holding a bridge.",
        "flat_heel_hold": "Longest deep-squat hold with the heels flat, in seconds.",
        "knee_to_wall": "Furthest toe-to-wall distance where the knee still touches the wall with the heel down. Record the worse side.",
        "dislocate_grip_width": "Hand-to-hand distance on the band or dowel for a straight-arm dislocate.",
        "straight_leg_raise": "Lying on your back, the angle of the straight raised leg from the floor. Record the worse side.",
    ]
}
