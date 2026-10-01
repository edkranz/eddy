import Foundation

/// Display strings for an imported activity. Formatting is locale-independent so it is testable.
struct ActivityPresentation: Equatable {
    let title: String
    let symbol: String
    let duration: String
    let distance: String?
    let pace: String?
    let heartRate: String?
    let elevation: String?
    let intensity: String

    init(_ activity: ImportedActivity, imperial: Bool = false) {
        let type = ImportedActivityType(rawValue: activity.type) ?? .other
        title = Self.title(type)
        symbol = Self.symbol(type)
        duration = Self.durationText(activity.duration)
        distance = activity.distanceM.map { Self.distanceText(meters: $0, imperial: imperial) }
        pace = type == .run || type == .walk ? Self.paceText(seconds: activity.duration, meters: activity.distanceM, imperial: imperial) : nil
        heartRate = activity.hrAvg.map { avg in
            let avgText = "\(Int(avg.rounded())) avg"
            return activity.hrMax.map { "\(avgText) · \(Int($0.rounded())) max bpm" } ?? "\(avgText) bpm"
        }
        elevation = Self.elevationText(ascent: activity.ascentM, descent: activity.descentM)
        intensity = activity.intensity?.label ?? "Auto"
    }

    static func title(_ type: ImportedActivityType) -> String {
        switch type {
        case .run: "Run"
        case .walk: "Walk"
        case .cycle: "Ride"
        case .swim: "Swim"
        case .yoga: "Yoga"
        case .flexibility: "Flexibility"
        case .other: "Workout"
        }
    }

    static func symbol(_ type: ImportedActivityType) -> String {
        switch type {
        case .run: "figure.run"
        case .walk: "figure.walk"
        case .cycle: "figure.outdoor.cycle"
        case .swim: "figure.pool.swim"
        case .yoga: "figure.yoga"
        case .flexibility: "figure.flexibility"
        case .other: "figure.mixed.cardio"
        }
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func distanceText(meters: Double, imperial: Bool) -> String {
        imperial ? String(format: "%.2f mi", meters / 1609.344) : String(format: "%.2f km", meters / 1000)
    }

    static func paceText(seconds: TimeInterval, meters: Double?, imperial: Bool) -> String? {
        guard let meters, meters > 0, seconds > 0 else { return nil }
        let perUnit = Int((seconds / meters * (imperial ? 1609.344 : 1000)).rounded())
        return String(format: "%d:%02d /%@", perUnit / 60, perUnit % 60, imperial ? "mi" : "km")
    }

    static func elevationText(ascent: Double?, descent: Double?) -> String? {
        switch (ascent, descent) {
        case (nil, nil): nil
        case let (up?, nil): "↑ \(Int(up.rounded())) m"
        case let (nil, down?): "↓ \(Int(down.rounded())) m"
        case let (up?, down?): "↑ \(Int(up.rounded())) m · ↓ \(Int(down.rounded())) m"
        }
    }
}
