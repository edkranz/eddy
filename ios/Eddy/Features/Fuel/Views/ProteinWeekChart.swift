import Charts
import SwiftUI

/// Daily protein as ink bars against a dashed ink target (Grey Ledger: every chart is ink). The target's value is named
/// in the card's title row (`ProteinTargetKey`), not on the plot, where it ran over the bars.
struct ProteinWeekChart: View {
    let days: [DailyProtein]
    let targetG: Double?
    /// Spec §7 G: the day Fuel shows ("YYYY-MM-DD"), marked with its grams; a tap on a bar picks its day.
    var selectedDay: String? = nil
    var onSelect: ((String) -> Void)? = nil
    @Environment(\.eddyPalette) private var palette
    @State private var rawSelection: Date?

    /// The day whose bar a tap at `date` lands on: the nearest day's midpoint, within 13 h (bars bin by the device
    /// calendar, which may not be the settings time zone).
    nonisolated static func day(nearest date: Date, in days: [DailyProtein]) -> DailyProtein? {
        let distance = { (d: DailyProtein) in abs(d.date.addingTimeInterval(43_200).timeIntervalSince(date)) }
        guard let best = days.min(by: { distance($0) < distance($1) }), distance(best) <= 13 * 3_600 else { return nil }
        return best
    }

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Protein (g)", day.totalG))
                    .foregroundStyle(palette.ink)
            }
            if let selected = days.first(where: { $0.day == selectedDay }) {
                RuleMark(x: .value("Selected", selected.date, unit: .day))
                    .foregroundStyle(palette.ink)
                    .annotation(position: .top, alignment: .center) {
                        Text("\(Int(selected.totalG.rounded())) g").eddyText(.caption).foregroundStyle(palette.ink)
                    }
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
        .chartXSelection(value: $rawSelection)
        // A tap selects too, not only a drag (the default selection gesture).
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { tap in proxy.selectXValue(at: tap.location.x) }
        }
        .onChange(of: rawSelection) { _, picked in
            guard let picked else { return }
            rawSelection = nil   // so a later tap at the same spot still selects
            guard let day = Self.day(nearest: picked, in: days) else { return }
            onSelect?(day.day)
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
