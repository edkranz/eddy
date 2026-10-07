import Charts
import SwiftUI

/// Daily protein as ink bars against a dashed ink target (Grey Ledger: every chart is ink).
struct ProteinWeekChart: View {
    let days: [DailyProtein]
    let targetG: Double?
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Protein (g)", day.totalG))
                    .foregroundStyle(palette.ink)
            }
            if let targetG {
                RuleMark(y: .value("Target", targetG))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(palette.ink)
                    .annotation(position: .top, alignment: .leading) {
                        Text("Target \(Int(targetG.rounded())) g").eddyText(.caption).foregroundStyle(.ink2)
                    }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow))
                    .font(.eddy(.caption))
                    .foregroundStyle(palette.ink2)
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(palette.hairline)
                AxisValueLabel().font(.eddy(.caption)).foregroundStyle(palette.ink2)
            }
        }
        .frame(height: 160)
        .accessibilityIdentifier("protein-week-chart")
    }
}
