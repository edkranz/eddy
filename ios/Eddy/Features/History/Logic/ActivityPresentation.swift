import Foundation

/// Display strings for an imported activity. Figures go through the shared formatters (`TimeText`, `UnitFormatter`),
/// so a run reads the same here as on Today's run card. Locale-independent, so it is testable.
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
        let units = UnitFormatter(system: imperial ? .imperial : .metric)
        duration = TimeText.duration(activity.duration)
        distance = activity.distanceM.map(units.distance(meters:))
        pace = type == .run || type == .walk ? Self.paceText(seconds: activity.duration, meters: activity.distanceM, units: units) : nil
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

    /// "5:00/km": the average pace, nil without a distance or a time.
    static func paceText(seconds: TimeInterval, meters: Double?, units: UnitFormatter) -> String? {
        guard let meters, meters > 0, seconds > 0 else { return nil }
        return units.pace(secondsPerKm: seconds / (meters / 1000))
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
