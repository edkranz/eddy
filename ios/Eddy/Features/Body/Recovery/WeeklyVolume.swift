import Foundation

/// Geometry for the "This week" bar: hard sets against the weekly target range. Fractions are of
/// `scaleMax`, which leaves room past the target so "over" is visible.
struct WeeklyVolume: Equatable, Sendable {
    enum Status: Equatable, Sendable { case below, inRange, above }

    let sets: Double
    let min: Double
    let max: Double

    var status: Status {
        sets < min ? .below : sets > max ? .above : .inRange
    }

    var scaleMax: Double { Swift.max(max * 1.25, sets, 1) }
    var fill: Double { Swift.min(Swift.max(sets, 0) / scaleMax, 1) }
    var bandStart: Double { Swift.min(min / scaleMax, 1) }
    var bandEnd: Double { Swift.min(max / scaleMax, 1) }
}
