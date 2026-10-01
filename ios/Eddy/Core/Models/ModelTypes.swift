import Foundation

/// sets.type and TemplateSet.type.
enum SetType: String, Codable, CaseIterable, Sendable {
    case warmup, normal, drop, failure, negative

    var shortLabel: String {
        switch self {
        case .warmup: "W"
        case .normal: ""
        case .drop: "D"
        case .failure: "F"
        case .negative: "N"
        }
    }
    var title: String { rawValue.capitalized }
}

/// exercises.tracking_type. Decides which inputs a set row shows.
enum TrackingType: String, Codable, CaseIterable, Sendable {
    case weightReps = "weight_reps"
    case bodyweightReps = "bodyweight_reps"
    case hold
    case repsPerSide = "reps_per_side"
    case holdPerSide = "hold_per_side"
    case duration
    case distanceDuration = "distance_duration"

    var title: String {
        switch self {
        case .weightReps: "Weight × reps"
        case .bodyweightReps: "Bodyweight reps (+added / −assist)"
        case .hold: "Hold (seconds)"
        case .repsPerSide: "Reps per side"
        case .holdPerSide: "Hold per side"
        case .duration: "Duration"
        case .distanceDuration: "Distance + duration"
        }
    }
    var isPerSide: Bool { self == .repsPerSide || self == .holdPerSide }
    var usesReps: Bool { [.weightReps, .bodyweightReps, .repsPerSide].contains(self) }
    var usesHold: Bool { self == .hold || self == .holdPerSide }
}

enum ExerciseCategory: String, Codable, CaseIterable, Sendable {
    case strength, calisthenics, stretch, mobility, cardio
    var title: String { rawValue.capitalized }
}

enum SetSide: String, Codable, CaseIterable, Sendable {
    case left, right
}

enum MuscleRole: String, Codable, CaseIterable, Sendable {
    case primary, secondary
}

/// One element of exercises.muscles.
struct ExerciseMuscle: Codable, Hashable, Sendable {
    var muscleId: String
    var role: MuscleRole
    enum CodingKeys: String, CodingKey { case muscleId = "muscle_id", role }
}

/// One element of exercises.media.
struct MediaItem: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case image, gif, video }
    var kind: Kind
    var url: String
    var credit: String?
    var license: String?
}

/// One element of user_settings.plates (per side).
struct PlateSpec: Codable, Hashable, Sendable {
    var kg: Double
    var count: Int
}

/// One element of user_settings.bands.
struct BandSpec: Codable, Hashable, Sendable {
    var color: String
    var kg: Double
}

/// Equipment vocabulary shared by exercises.equipment and equipment_profiles.equipment
/// (M1a contract addition 3). Both columns are JSON arrays; `[]` means bodyweight only.
enum EquipmentCatalog {
    static let all: [String] = [
        "barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "bands", "medicine_ball",
        "exercise_ball", "foam_roller", "bench", "pull_up_bar", "dip_bars", "rings", "parallettes", "other",
    ]

    /// Filter value meaning "needs no equipment" (matches `equipment == []`).
    static let bodyweightFilter = "bodyweight"

    /// "pull_up_bar" → "Pull-up bar", "ez_bar" → "EZ bar".
    static func title(_ id: String) -> String {
        switch id {
        case bodyweightFilter: return "Bodyweight"
        case "ez_bar": return "EZ bar"
        case "pull_up_bar": return "Pull-up bar"
        default:
            let words = id.replacingOccurrences(of: "_", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    /// "Barbell, Bench" or "Bodyweight".
    static func describe(_ equipment: [String]) -> String {
        equipment.isEmpty ? "Bodyweight" : equipment.map(title).joined(separator: ", ")
    }
}
