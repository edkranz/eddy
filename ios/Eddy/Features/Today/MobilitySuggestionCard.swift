import SwiftUI

struct MobilitySuggestionCard: View {
    let suggestion: MobilitySuggestion
    let muscleName: (String) -> String
    let onStart: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Stretch dose", systemImage: "figure.flexibility").font(.headline)
                Spacer()
                Button("Dismiss for today", systemImage: "xmark", action: onDismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            ForEach(suggestion.deficits.prefix(3), id: \.muscleId) { deficit in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(muscleName(deficit.muscleId))
                        Spacer()
                        Text("\(deficit.minutes, format: .number.precision(.fractionLength(0...1))) / \(Int(deficit.target)) min this week")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: min(deficit.minutes, deficit.target), total: deficit.target)
                }
            }
            Button(action: onStart) {
                Label("Start \(suggestion.templateName)", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.background.secondary, in: .rect(cornerRadius: 16))
    }
}
