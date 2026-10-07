import SwiftUI

/// Progress to a skill's next step as an ink 20-cell gauge (Grey Ledger: the ring became a gauge), with the number.
struct ProgressRing: View {
    /// 0...1
    let progress: Double
    var lineWidth: CGFloat = 6

    var body: some View {
        let clamped = progress.isFinite ? min(max(progress, 0), 1) : 0
        HStack(spacing: 8) {
            EddyGauge(percent: clamped * 100)
            Text("\(Int((clamped * 100).rounded()))%")
                .eddyText(.caption, weight: .bold)
                .frame(minWidth: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress to next step")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}
