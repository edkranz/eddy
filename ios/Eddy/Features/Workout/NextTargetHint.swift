import SwiftUI

/// Shown under an exercise's name in the live workout (a section header, so text case is kept as written).
struct NextTargetHint: View {
    let exerciseId: String
    let units: UnitFormatter
    @Environment(AppModel.self) private var app

    var body: some View {
        if let next = app.trainingState.next(for: exerciseId) {
            VStack(alignment: .leading, spacing: 2) {
                if let target = next.nextTarget, let text = NextTargetFormatter.text(target, units: units, showRIR: app.tracksRIR) {
                    Text(text).eddyText(.caption).foregroundStyle(.ink2)
                }
                if next.deloadFlag != nil {
                    EddyWarning("Deload suggested", style: .caption)
                }
            }
            .textCase(nil)
            .accessibilityIdentifier("nextTarget-\(exerciseId)")
        }
    }
}
