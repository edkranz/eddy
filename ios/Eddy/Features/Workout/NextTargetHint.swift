import SwiftUI

/// Shown under an exercise's name in the live workout (a section header, so text case is kept as written).
struct NextTargetHint: View {
    let exerciseId: String
    let units: UnitFormatter
    @Environment(AppModel.self) private var app
    @State private var explainingDeload = false

    var body: some View {
        if let next = app.trainingState.next(for: exerciseId) {
            VStack(alignment: .leading, spacing: 2) {
                if let target = next.nextTarget, let text = NextTargetFormatter.text(target, units: units, showRIR: app.tracksRIR) {
                    Text(text).eddyText(.caption).foregroundStyle(.ink2)
                }
                if let flag = next.deloadFlag {
                    Button { explainingDeload = true } label: {
                        EddyWarning("Deload suggested", style: .caption)
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: EddyLayout.minTap, alignment: .leading)
                    .accessibilityHint("Shows what this means")
                    .accessibilityIdentifier("deloadSuggested-\(exerciseId)")
                    .alert("Deload suggested", isPresented: $explainingDeload) {
                        Button("Got it", role: .cancel) {}
                    } message: {
                        Text(Self.explanation(reasons: flag.reasons))
                    }
                }
            }
            .textCase(nil)
            .accessibilityIdentifier("nextTarget-\(exerciseId)")
        }
    }

    /// What a deload is, and why it was suggested for this exercise.
    static func explanation(reasons: [String]) -> String {
        let why = reasons.compactMap { reasonText[$0] }
        var text = "A deload is a lighter week: less weight or fewer sets, so your body can recover and come back stronger."
        if !why.isEmpty { text += "\n\nWhy now:\n" + why.map { "• " + $0 }.joined(separator: "\n") }
        return text
    }

    private static let reasonText: [String: String] = [
        "e1rm_stall": "Your estimated max on this exercise has stopped rising.",
        "rir_drift": "Sets are getting harder than planned (fewer reps left in reserve).",
        "recovery_not_rebounding": "Your recovery isn't bouncing back between sessions.",
        "no_deload_8w": "You haven't deloaded in about 8 weeks.",
    ]
}
