import Foundation

struct AltitudePoint: Sendable, Equatable {
    var altitude: Double
    /// CLLocation.verticalAccuracy; negative means invalid.
    var verticalAccuracy: Double
}

/// Total climb and descent from GPS altitudes, with a 3 m hysteresis so barometric/GPS noise is not counted.
enum ElevationCalculator {
    static let hysteresisM = 3.0
    static let maxVerticalAccuracyM = 20.0

    static func gainAndLoss(_ points: [AltitudePoint]) -> (ascentM: Double, descentM: Double)? {
        let valid = points.filter {
            $0.altitude.isFinite && $0.verticalAccuracy >= 0 && $0.verticalAccuracy <= maxVerticalAccuracyM
        }
        guard let first = valid.first, valid.count >= 2 else { return nil }
        var reference = first.altitude
        var ascent = 0.0
        var descent = 0.0
        for point in valid.dropFirst() {
            let delta = point.altitude - reference
            if delta >= hysteresisM {
                ascent += delta
                reference = point.altitude
            } else if delta <= -hysteresisM {
                descent -= delta
                reference = point.altitude
            }
        }
        return (ascent, descent)
    }
}
