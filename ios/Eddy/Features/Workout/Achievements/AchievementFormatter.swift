import Foundation

/// The PR toast over the live workout: "PR · Heaviest weight", "Bench Press  65 kg × 8", then the other records small.
struct PRToast: Equatable, Sendable, Identifiable {
    /// Increases with every toast, so a second toast for the same set is a new one.
    var id: Int
    var setId: UUID
    var exerciseName: String
    /// The set as logged: "65 kg × 8", "+10 kg × 5", "BW × 12", "45s".
    var setText: String
    /// The most significant record: "Heaviest weight", "e1RM 80.9 kg".
    var headline: String
    /// The other records this set set, least significant last.
    var details: [String]

    /// What VoiceOver says when the toast appears (it never gets focus).
    var announcement: String {
        "Personal record. \(exerciseName), \(setText). " + ([headline] + details).joined(separator: ", ") + "."
    }

    /// The lock-screen notification when the set was ticked from the Live Activity.
    var notificationTitle: String { "New PR · \(exerciseName)" }
    var notificationBody: String { ([setText, headline] + details).joined(separator: " · ") }
}

/// Words for `Achievement`s: the toast's lines, its notification and the finish recap's workout totals.
enum AchievementFormatter {
    /// A short phrase for one record: "Heaviest weight", "e1RM 80.9 kg", "Most reps at 60 kg", "Set volume 520 kg".
    static func phrase(_ a: Achievement, trackingType: String, formatter: UnitFormatter) -> String {
        switch a.kind {
        case .heaviestWeight:
            return trackingType == TrackingTypes.bodyweightReps ? "Heaviest added weight" : "Heaviest weight"
        case .bestE1RM:
            return "e1RM \(formatter.format(kg: a.value))"
        case .mostRepsAtWeight:
            return "Most reps at \(weightLabel(a.weightKey ?? 0, trackingType: trackingType, formatter: formatter))"
        case .longestHold:
            return "Longest hold \(UnitFormatter.duration(a.value))"
        case .bestVolumeSet:
            return "Set volume \(volume(a.value, formatter))"
        case .sessionVolume:
            return "Workout volume \(volume(a.value, formatter))"
        case .sessionReps:
            return "Workout reps \(Int(safely: a.value) ?? 0)"
        }
    }

    /// The toast's headline and details. A new heaviest weight is always also the most reps at that weight, so that
    /// rep record is not repeated under it.
    static func lines(_ achievements: [Achievement], trackingType: String,
                      formatter: UnitFormatter) -> (headline: String, details: [String])? {
        var shown = achievements.sorted { $0.kind < $1.kind }
        if shown.contains(where: { $0.kind == .heaviestWeight }) { shown.removeAll { $0.kind == .mostRepsAtWeight } }
        let phrases = shown.map { phrase($0, trackingType: trackingType, formatter: formatter) }
        guard let headline = phrases.first else { return nil }
        return (headline, Array(phrases.dropFirst()))
    }

    /// The finish recap's line for a workout total: "Most volume in a workout: 2450 kg".
    static func recapLabel(_ a: Achievement, formatter: UnitFormatter) -> String {
        switch a.kind {
        case .sessionReps: return "Most reps in a workout: \(Int(safely: a.value) ?? 0) reps"
        default: return "Most volume in a workout: \(volume(a.value, formatter))"
        }
    }

    /// Whole numbers in the user's unit: "2450 kg".
    static func volume(_ kg: Double, _ formatter: UnitFormatter) -> String {
        "\(UnitFormatter.trim(formatter.displayWeight(kg), maxFractionDigits: 0)) \(formatter.weightUnit)"
    }

    /// `PRFormatter.weightLabel` in the toast's units: "60 kg", "bodyweight", "BW +10 kg".
    static func weightLabel(_ key: Double, trackingType: String, formatter: UnitFormatter) -> String {
        guard trackingType == TrackingTypes.bodyweightReps else { return formatter.format(kg: key) }
        if key == 0 { return "bodyweight" }
        return key > 0 ? "BW +\(formatter.format(kg: key))" : "BW −\(formatter.format(kg: abs(key)))"
    }
}
