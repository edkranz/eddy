import Charts
import SwiftUI

enum BestSetAxis {
    static func value(_ point: BestSetPoint, trackingType: String, imperial: Bool) -> Double {
        if TrackingTypes.isHold(trackingType) { return point.holdS ?? 0 }
        if trackingType == TrackingTypes.bodyweightReps { return Double(point.reps ?? 0) }
        return MeasureUnits.toDisplay(point.weightKg ?? 0, .mass, imperial: imperial)
    }

    static func label(trackingType: String, imperial: Bool) -> String {
        if TrackingTypes.isHold(trackingType) { return "Hold (s)" }
        if trackingType == TrackingTypes.bodyweightReps { return "Reps" }
        return "Weight (\(MeasureUnits.displayUnit(.mass, imperial: imperial)))"
    }
}

struct ProgressChart: View {
    let metric: ProgressMetric
    let state: ExerciseProgressState

    private var massUnit: String { MeasureUnits.displayUnit(.mass, imperial: state.imperial) }
    private func mass(_ kg: Double) -> Double { MeasureUnits.toDisplay(kg, .mass, imperial: state.imperial) }

    var body: some View {
        switch metric {
        case .e1rm:
            Chart(state.result.e1rm) { point in
                LineMark(x: .value("Date", point.at), y: .value("e1RM", mass(point.value)))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Date", point.at), y: .value("e1RM", mass(point.value)))
                    .foregroundStyle(point.approximate ? Color.orange : Color.accentColor)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel("e1RM (\(massUnit))")
        case .bestSet:
            let label = BestSetAxis.label(trackingType: state.trackingType, imperial: state.imperial)
            Chart(state.result.bestSets) { point in
                let y = BestSetAxis.value(point, trackingType: state.trackingType, imperial: state.imperial)
                LineMark(x: .value("Date", point.at), y: .value(label, y))
                PointMark(x: .value("Date", point.at), y: .value(label, y))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(label)
        case .volume:
            Chart(state.result.volume) { week in
                BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear), y: .value("Volume", mass(week.kg)))
            }
            .chartYAxisLabel("Weekly volume (\(massUnit))")
        }
    }
}
