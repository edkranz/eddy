import SwiftUI

/// Settings → Protein (M9): the g/kg target (1.2–2.2 in 0.1 steps) and the daily grams it gives today.
struct ProteinSettingsSection: View {
    let gPerKg: Double
    let bodyweightKg: Double?
    let onChange: (Double) -> Void

    var body: some View {
        Section {
            Stepper(value: Binding(get: { gPerKg }, set: onChange), in: ProteinMath.gPerKgRange, step: 0.1) {
                LabeledContent("Protein target", value: "\(DecimalInput.format(gPerKg)) g/kg")
            }
            .accessibilityIdentifier("protein-g-per-kg")
            if let target = ProteinMath.target(gPerKg: gPerKg, bodyweightKg: bodyweightKg) {
                LabeledContent("Daily target", value: "\(Int(target.rounded())) g")
            } else {
                Text("Log your body weight to see your daily target.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Protein")
        } footer: {
            Text("1.6 g/kg a day is the evidence-based default; about 2.2 g/kg is the upper end of any added benefit.")
        }
    }
}
