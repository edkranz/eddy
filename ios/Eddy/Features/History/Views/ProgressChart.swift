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

/// Exercise progress in ink (Grey Ledger §4): solid points, hollow ones where the e1RM is approximate (assisted).
struct ProgressChart: View {
    let metric: ProgressMetric
    let state: ExerciseProgressState
    @Environment(\.eddyPalette) private var palette

    private var massUnit: String { MeasureUnits.displayUnit(.mass, imperial: state.imperial) }
    private func mass(_ kg: Double) -> Double { MeasureUnits.toDisplay(kg, .mass, imperial: state.imperial) }

    var body: some View {
        switch metric {
        case .e1rm:
            Chart(state.result.e1rm) { point in
                LineMark(x: .value("Date", point.at), y: .value("e1RM", mass(point.value)))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(palette.ink)
                PointMark(x: .value("Date", point.at), y: .value("e1RM", mass(point.value)))
                    .foregroundStyle(palette.ink)
                    .symbol {
                        if point.approximate {
                            Circle().strokeBorder(palette.ink, lineWidth: 1.5)
                                .background { Circle().fill(palette.paper) }
                                .frame(width: 8, height: 8)
                        } else {
                            Circle().fill(palette.ink).frame(width: 7, height: 7)
                        }
                    }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel("e1RM (\(massUnit))")
            .eddyChartAxes(palette)
        case .bestSet:
            let label = BestSetAxis.label(trackingType: state.trackingType, imperial: state.imperial)
            Chart(state.result.bestSets) { point in
                let y = BestSetAxis.value(point, trackingType: state.trackingType, imperial: state.imperial)
                LineMark(x: .value("Date", point.at), y: .value(label, y))
                    .foregroundStyle(palette.ink)
                PointMark(x: .value("Date", point.at), y: .value(label, y))
                    .foregroundStyle(palette.ink)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(label)
            .eddyChartAxes(palette)
        case .volume:
            Chart(state.result.volume) { week in
                BarMark(x: .value("Week", week.weekStart, unit: .weekOfYear), y: .value("Volume", mass(week.kg)))
                    .foregroundStyle(palette.ink)
            }
            .chartYAxisLabel("Weekly volume (\(massUnit))")
            .eddyChartAxes(palette)
        }
    }
}
