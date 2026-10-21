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
/// One element of exercises.media (contracts §9): free-exercise-db stills, ExerciseDB GIFs and YouTube clips.
/// Decoding is tolerant: an unknown `kind` or `source` decodes (and is skipped by the player), and a missing `url`
/// reads as "" (YouTube items play from `video_id`).
struct MediaItem: Codable, Hashable, Sendable {
    /// Open set of kinds, so a kind added by a later data build does not fail decoding.
    struct Kind: RawRepresentable, Codable, Hashable, Sendable {
        let rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        static let image = Kind(rawValue: "image")
        static let gif = Kind(rawValue: "gif")
        static let video = Kind(rawValue: "video")

        init(from decoder: any Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(rawValue)
        }
    }

    var kind: Kind
    var url: String
    var credit: String?
    var license: String?
    /// `fedb_img`, `edb_gif`, `youtube`, or a source this build does not know.
    var source: String?
    var videoId: String?
    var startS: Int?
    var endS: Int?
    var title: String?

    init(kind: Kind, url: String, credit: String?, license: String?, source: String? = nil, videoId: String? = nil,
         startS: Int? = nil, endS: Int? = nil, title: String? = nil) {
        self.kind = kind; self.url = url; self.credit = credit; self.license = license; self.source = source
        self.videoId = videoId; self.startS = startS; self.endS = endS; self.title = title
    }

    enum CodingKeys: String, CodingKey {
        case kind, url, credit, license, source, title
        case videoId = "video_id", startS = "start_s", endS = "end_s"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        credit = try? c.decodeIfPresent(String.self, forKey: .credit)
        license = try? c.decodeIfPresent(String.self, forKey: .license)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        videoId = try? c.decodeIfPresent(String.self, forKey: .videoId)
        startS = (try? c.decodeIfPresent(Double.self, forKey: .startS)).flatMap { $0.map { Int($0) } }
        endS = (try? c.decodeIfPresent(Double.self, forKey: .endS)).flatMap { $0.map { Int($0) } }
        title = try? c.decodeIfPresent(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(url, forKey: .url)
        try c.encodeIfPresent(credit, forKey: .credit)
        try c.encodeIfPresent(license, forKey: .license)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(videoId, forKey: .videoId)
        try c.encodeIfPresent(startS, forKey: .startS)
        try c.encodeIfPresent(endS, forKey: .endS)
        try c.encodeIfPresent(title, forKey: .title)
    }

    /// Decodes a media array element by element: entries that are not objects or have no `kind` are dropped
    /// instead of failing the whole array. Accepts the array as a JSON value or a JSON string.
    static func decodeList(_ value: JSONValue?) -> [MediaItem] {
        var value = value
        if case .string(let text)? = value, let data = text.data(using: .utf8) {
            value = try? JSONDecoder().decode(JSONValue.self, from: data)
        }
        guard case .array(let elements)? = value else { return [] }
        return elements.compactMap { try? $0.decode(MediaItem.self) }
    }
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
        "exercise_ball", "foam_roller", "bench", "pull_up_bar", "dip_bars", "rings", "parallettes", "squat_rack", "box",
        "back_extension_bench", "ghd", "landmine", "sled", "trap_bar", "suspension_trainer", "other",
    ]

    /// A short description for the items whose name needs one (data/src/vocab.ts is the source of truth).
    static func detail(_ id: String) -> String? {
        switch id {
        case "squat_rack": "Squat or power rack"
        case "box": "Box, step or sturdy platform"
        case "back_extension_bench": "45° or 90° hyperextension bench"
        case "ghd": "Glute-ham developer"
        case "suspension_trainer": "TRX-style straps"
        default: nil
        }
    }

    /// Filter value meaning "needs no equipment" (matches `equipment == []`).
    static let bodyweightFilter = "bodyweight"

    /// "pull_up_bar" → "Pull-up bar", "ez_bar" → "EZ bar".
    static func title(_ id: String) -> String {
        switch id {
        case bodyweightFilter: return "Bodyweight"
        case "ez_bar": return "EZ bar"
        case "pull_up_bar": return "Pull-up bar"
        case "box": return "Box or step"
        case "ghd": return "GHD"
        default:
            let words = id.replacingOccurrences(of: "_", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    /// Spellings of "no equipment" the catalogue and old rows use; free inside any set (the backend's `doable.ts`).
    private static let freeSpellings: Set<String> = ["", "body only", "bodyweight", "body weight", "none"]

    /// An equipment item as the doable check compares it: trimmed and lower-case.
    static func normalized(_ item: String) -> String {
        item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Whether `equipment`, or any alternative set, is fully inside `available` (the backend's `isDoable`). Each item is
    /// normalised, and a bodyweight spelling needs nothing; so `[]`, `["body only"]` and an empty alternative are
    /// always doable. `other` is an ordinary item.
    static func isDoable(equipment: [String], alternatives: [[String]], available: Set<String>) -> Bool {
        let have = Set(available.map(normalized))
        func fits(_ set: [String]) -> Bool {
            set.allSatisfy { item in
                let n = normalized(item)
                return freeSpellings.contains(n) || have.contains(n)
            }
        }
        return fits(equipment) || alternatives.contains(where: fits)
    }

    /// "Barbell, Bench" or "Bodyweight".
    static func describe(_ equipment: [String]) -> String {
        equipment.isEmpty ? "Bodyweight" : equipment.map(title).joined(separator: ", ")
    }
}
