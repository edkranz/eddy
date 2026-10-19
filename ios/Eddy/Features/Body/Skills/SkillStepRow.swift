import SwiftUI

struct SkillStepRow: View {
    let step: SkillStep
    let status: SkillStepStatus
    let branchFrom: String?
    let externalRequirements: [String]
    /// The row opens the step's exercise (spec §13 K1).
    var showsChevron = false
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        // The current step's name stands out (`primary`); the others read as the ladder around it.
        EddyRow(step.name, subtitle: step.criterion?.displayText, details: details,
                prominence: status == .current ? .primary : .secondary,
                leading: Image(systemName: icon).font(.eddy(.title)).foregroundStyle(color).frame(width: 28)) {
            if showsChevron { EddyChevron() }
        }
        // A row of the ladder's card; the current step is highlighted.
        .listRowBackground(EddyCardRowFill(fill: status == .current ? palette.cell : nil))
        .accessibilityElement(children: .combine)
        .accessibilityValue(status.rawValue)
    }

    private var details: [String] {
        var lines: [String] = []
        if let branchFrom { lines.append("Branches from \(branchFrom)") }
        if !externalRequirements.isEmpty { lines.append("Requires: \(externalRequirements.joined(separator: ", "))") }
        return lines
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
