import SwiftUI

struct SkillStepRow: View {
    let step: SkillStep
    let status: SkillStepStatus
    let branchFrom: String?
    let externalRequirements: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.name).font(status == .current ? .headline : .body)
                if let criterion = step.criterion {
                    Text(criterion.displayText).font(.caption).foregroundStyle(.secondary)
                }
                if let branchFrom {
                    Text("Branches from \(branchFrom)").font(.caption2).foregroundStyle(.secondary)
                }
                if !externalRequirements.isEmpty {
                    Text("Requires: \(externalRequirements.joined(separator: ", "))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .listRowBackground(status == .current ? Color.accentColor.opacity(0.12) : nil)
        .accessibilityElement(children: .combine)
        .accessibilityValue(status.rawValue)
    }

    private var icon: String {
        switch status {
        case .done: "checkmark.circle.fill"
        case .current: "target"
        case .next: "circle.dashed"
        case .locked: "lock"
        }
    }

    private var color: Color {
        switch status {
        case .done: .green
        case .current: .accentColor
        case .next: .secondary
        case .locked: Color.secondary.opacity(0.5)
        }
    }
}
