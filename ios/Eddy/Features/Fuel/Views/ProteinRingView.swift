import SwiftUI

struct ProteinRingView: View {
    let summary: ProteinSummaryValue
    var size: CGFloat = 140

    private var progress: Double {
        guard let target = summary.targetG, target > 0 else { return 0 }
        return min(summary.todayG / target, 1)
    }

    private var reached: Bool {
        guard let target = summary.targetG else { return false }
        return summary.todayG >= target
    }

    private var accessibilityText: String {
        if let target = summary.targetG {
            return "Protein today \(Int(summary.todayG.rounded())) of \(Int(target.rounded())) grams"
        }
        return "Protein today \(Int(summary.todayG.rounded())) grams, no target set"
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: size * 0.1)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(reached ? Color.green : Color.accentColor,
                            style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.snappy, value: progress)
                VStack(spacing: 2) {
                    Text("\(Int(summary.todayG.rounded())) g")
                        .font(.title2.bold())
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if let target = summary.targetG {
                        Text("of \(Int(target.rounded())) g").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("no target").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("protein-ring")

            if summary.targetG == nil {
                Text("Log your body weight to set a protein target.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("7-day avg \(Int(summary.avg7dG.rounded())) g")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
