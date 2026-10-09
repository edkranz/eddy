import Foundation

enum PRFormatter {
    static func title(_ record: PRRecord, trackingType: String, imperial: Bool) -> String {
        switch record.kind {
        case .heaviestWeight:
            return trackingType == TrackingTypes.bodyweightReps ? "Heaviest added weight" : "Heaviest weight"
        case .bestE1RM:
            return "Best e1RM"
        case .bestVolumeSet:
            return "Best set volume"
        case .longestHold:
            return "Longest hold"
        case .mostRepsAtWeight:
            return "Most reps at \(weightLabel(record.weightKg ?? 0, trackingType: trackingType, imperial: imperial))"
        }
    }

    static func value(_ record: PRRecord, imperial: Bool) -> String {
        switch record.kind {
        case .heaviestWeight, .bestE1RM, .bestVolumeSet:
            return MeasureUnits.format(record.value, .mass, imperial: imperial)
        case .longestHold:
            // As the set itself reads (`SetFormatter`, the live workout): "45 s", "12.5 s", "1:30".
            return TimeText.short(record.value)
        case .mostRepsAtWeight:
            return "\(Int(record.value)) reps"
        }
    }

    static func label(_ record: PRRecord, trackingType: String, imperial: Bool) -> String {
        "\(title(record, trackingType: trackingType, imperial: imperial)): \(value(record, imperial: imperial))"
    }

    /// For bodyweight exercises the key is added − assisted load, so 0 is plain bodyweight.
    static func weightLabel(_ key: Double, trackingType: String, imperial: Bool) -> String {
        guard trackingType == TrackingTypes.bodyweightReps else { return MeasureUnits.format(key, .mass, imperial: imperial) }
        if key == 0 { return "bodyweight" }
        let amount = MeasureUnits.format(abs(key), .mass, imperial: imperial)
        return key > 0 ? "BW +\(amount)" : "BW −\(amount)"
    }
}
