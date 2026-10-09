import Charts
import SwiftUI

struct MeasurementChart: View {
    let points: [BodyMeasurement]
    let dimension: MeasureUnits.Dimension
    let imperial: Bool
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        Chart(points, id: \.id) { m in
            let y = MeasureUnits.toDisplay(m.value, dimension, imperial: imperial)
            LineMark(x: .value("Date", m.at), y: .value("Value", y))
                .interpolationMethod(.monotone)
                .foregroundStyle(palette.ink)
            PointMark(x: .value("Date", m.at), y: .value("Value", y))
                .foregroundStyle(palette.ink)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(MeasureUnits.displayUnit(dimension, imperial: imperial))
        .eddyChartAxes(palette)
        .overlay {
            if points.isEmpty { Text("No entries yet").eddyText(.body).foregroundStyle(.ink2) }
        }
    }
}
