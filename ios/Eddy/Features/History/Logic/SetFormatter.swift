import Foundation

struct SetSummary: Sendable, Equatable {
    var type: String
    var side: String? = nil
    var weightKg: Double? = nil
    var addedKg: Double? = nil
    var assistKg: Double? = nil
    var reps: Int? = nil
    var holdS: Double? = nil
    var durationS: Double? = nil
    var distanceM: Double? = nil
    var rir: Int? = nil
}

enum SetFormatter {
    private static let typePrefix = ["warmup": "W", "drop": "D", "failure": "F", "negative": "N"]

    static func describe(_ s: SetSummary, trackingType: String, imperial: Bool) -> String {
        var text: String
        switch trackingType {
        case TrackingTypes.weightReps, TrackingTypes.repsPerSide:
            text = "\(weight(s.weightKg ?? 0, imperial)) × \(s.reps ?? 0)"
        case TrackingTypes.bodyweightReps:
            var load = "BW"
            if let added = s.addedKg, added > 0 { load += " +\(weight(added, imperial))" }
            if let assist = s.assistKg, assist > 0 { load += " −\(weight(assist, imperial))" }
            text = "\(load) × \(s.reps ?? 0)"
        case TrackingTypes.hold, TrackingTypes.holdPerSide:
            text = "\(MeasureUnits.number(s.holdS ?? 0)) s"
        case TrackingTypes.duration:
            text = clock(s.durationS ?? 0)
        case TrackingTypes.distanceDuration:
            text = "\(String(format: "%.2f", (s.distanceM ?? 0) / 1000)) km in \(clock(s.durationS ?? 0))"
        default:
            text = "\(s.reps ?? 0) reps"
        }
        if let side = s.side { text += side == "left" ? " (L)" : " (R)" }
        if let rir = s.rir { text += " @ RIR \(rir >= 5 ? "5+" : String(rir))" }
        if let prefix = typePrefix[s.type] { text = "\(prefix) · \(text)" }
        return text
    }

    private static func weight(_ kg: Double, _ imperial: Bool) -> String {
        MeasureUnits.format(kg, .mass, imperial: imperial)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(safely: seconds.rounded()) ?? 0
        return String(format: "%ld:%02ld", total / 60, total % 60)
    }
}
