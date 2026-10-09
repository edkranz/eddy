import SwiftUI

struct SkillStepRow: View {
    let step: SkillStep
    let status: SkillStepStatus
    let branchFrom: String?
    let externalRequirements: [String]
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        // The current step's name stands out (`primary`); the others read as the ladder around it.
        EddyRow(step.name, subtitle: step.criterion?.displayText, prominence: status == .current ? .primary : .secondary) {
            Image(systemName: icon)
                .font(.eddy(.title))
                .foregroundStyle(color)
                .frame(width: 28)
        } details: {
            if let branchFrom {
                Text("Branches from \(branchFrom)")
            }
            if !externalRequirements.isEmpty {
                Text("Requires: \(externalRequirements.joined(separator: ", "))")
            }
        } trailing: {
            EmptyView()
        }
        // A row of the ladder's card; the current step is highlighted.
        .listRowBackground(EddyCardRowFill(fill: status == .current ? palette.cell : nil))
        .accessibilityElement(children: .combine)
        .accessibilityValue(status.rawValue)
    }

    private var icon: String {
        switch status {
        case .done: "checkmark.square"
        case .current: "target"
        case .next: "circle.dashed"
        case .locked: "lock"
        }
    }

    private var color: Color {
        switch status {
        case .done, .current: palette.ink
        case .next, .locked: palette.ink2
        }
    }
}
