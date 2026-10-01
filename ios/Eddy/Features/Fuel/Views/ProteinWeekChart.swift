import Charts
import SwiftUI

struct ProteinWeekChart: View {
    let days: [DailyProtein]
    let targetG: Double?

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Protein (g)", day.totalG))
                    .foregroundStyle(targetG.map { day.totalG >= $0 } == true ? Color.green : Color.accentColor)
            }
            if let targetG {
                RuleMark(y: .value("Target", targetG))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, alignment: .leading) {
                        Text("Target \(Int(targetG.rounded())) g").font(.caption2).foregroundStyle(.secondary)
                    }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow))
            }
        }
        .frame(height: 160)
        .accessibilityIdentifier("protein-week-chart")
    }
}
