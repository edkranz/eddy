import SwiftUI

struct MobilitySuggestionCard: View {
    let suggestion: MobilitySuggestion
    let muscleName: (String) -> String
    let onStart: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
            ForEach(suggestion.deficits.prefix(3), id: \.muscleId) { deficit in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(muscleName(deficit.muscleId)).eddyText(.body)
                        Spacer()
                        Text("\(deficit.minutes, format: .number.precision(.fractionLength(0...1))) / \(Int(deficit.target)) min this week")
                            .eddyText(.caption)
                            .foregroundStyle(.ink2)
                    }
                    EddyGauge(percent: deficit.target > 0 ? min(deficit.minutes, deficit.target) / deficit.target * 100 : 0)
                }
            }
            // Side by side when the routine's name fits; otherwise stacked, so "Start …" is never cut off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { buttons(dismissFullWidth: false) }
                VStack(spacing: 6) { buttons(dismissFullWidth: true) }
            }
        }
    }

    @ViewBuilder
    private func buttons(dismissFullWidth: Bool) -> some View {
        EddyButton("Start \(suggestion.templateName)", action: onStart)
        EddyButton("Dismiss", kind: .secondary, fullWidth: dismissFullWidth, action: onDismiss)
            .accessibilityLabel("Dismiss for today")
    }
}
