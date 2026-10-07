import SwiftUI

struct SkillStepRow: View {
    let step: SkillStep
    let status: SkillStepStatus
    let branchFrom: String?
    let externalRequirements: [String]
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.eddy(.title))
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.name).font(.eddy(status == .current ? .headline : .body))
                if let criterion = step.criterion {
                    Text(criterion.displayText).font(.eddy(.caption)).foregroundStyle(.ink2)
                }
                if let branchFrom {
                    Text("Branches from \(branchFrom)").font(.eddy(.caption)).foregroundStyle(.ink2)
                }
                if !externalRequirements.isEmpty {
                    Text("Requires: \(externalRequirements.joined(separator: ", "))").font(.eddy(.caption)).foregroundStyle(.ink2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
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
