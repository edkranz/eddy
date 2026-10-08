import Charts
import SwiftUI

/// Daily protein as ink bars against a dashed ink target (Grey Ledger: every chart is ink). The target's value is named
/// in the card's title row (`ProteinTargetKey`), not on the plot, where it ran over the bars.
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

/// The week chart's key, on the right of its card's title row: a dashed sample of the target line and "Target 131 g".
struct ProteinTargetKey: View {
    let targetG: Double

    var body: some View {
        HStack(spacing: 6) {
            EddyLineShape()
                .stroke(.ink, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(width: 14, height: 1)
                .accessibilityHidden(true)
            Text("Target \(Int(targetG.rounded())) g").eddyText(.caption).foregroundStyle(.ink2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("protein-week-target")
    }
}
