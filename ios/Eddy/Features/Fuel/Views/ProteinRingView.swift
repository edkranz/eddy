import SwiftUI

/// Protein today (Grey Ledger): a `stat`-sized number with its target and an ink gauge (the 7-day average is in Fuel's
/// chart). Named for the ring it replaced.
struct ProteinRingView: View {
    let summary: ProteinSummaryValue
    /// Kept for callers; the gauge fills the width it is given.
    var size: CGFloat = 140

    private var percent: Double {
        guard let target = summary.targetG, target > 0 else { return 0 }
        return min(summary.todayG / target, 1) * 100
    }

    private var accessibilityText: String {
        if let target = summary.targetG {
            return "Protein today \(Int(summary.todayG.rounded())) of \(Int(target.rounded())) grams"
        }
        return "Protein today \(Int(summary.todayG.rounded())) grams, no target set. Log your weight to set one"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(summary.todayG.rounded()))")
                        .eddyText(.stat)
                        .contentTransition(.numericText())
                    if let target = summary.targetG {
                        Text("/ \(Int(target.rounded())) g").eddyText(.caption).foregroundStyle(.ink2)
                    } else {
                        Text("g · no target").eddyText(.caption).foregroundStyle(.ink2)
                    }
                    Spacer(minLength: 8)
                    Text("\(Int(percent.rounded()))%").eddyText(.data).opacity(summary.targetG == nil ? 0 : 1)
                }
                EddyGauge(percent: percent)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("protein-ring")

        }
    }
}
