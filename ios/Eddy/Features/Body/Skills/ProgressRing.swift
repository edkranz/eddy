import SwiftUI

struct ProgressRing: View {
    /// 0...1
    let progress: Double
    var lineWidth: CGFloat = 6

    var body: some View {
        let clamped = min(max(progress, 0), 1)
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(clamped >= 1 ? Color.green : Color.accentColor,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityLabel("Progress to next step")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}
