import Charts
import SwiftUI

struct MeasurementChart: View {
    let points: [BodyMeasurement]
    let dimension: MeasureUnits.Dimension
    let imperial: Bool

    var body: some View {
        Chart(points, id: \.id) { m in
            let y = MeasureUnits.toDisplay(m.value, dimension, imperial: imperial)
            LineMark(x: .value("Date", m.at), y: .value("Value", y))
                .interpolationMethod(.monotone)
            PointMark(x: .value("Date", m.at), y: .value("Value", y))
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(MeasureUnits.displayUnit(dimension, imperial: imperial))
        .overlay {
            if points.isEmpty { Text("No entries yet.").foregroundStyle(.secondary) }
        }
    }
}
