import SwiftUI

// MARK: - Sheet and editor top bars

// The one rule for a sheet's (or an editor's) top bar, so every sheet reads the same:
// - Cancel / Close on the left: `.cancellationAction`, a secondary key (`cell` face, ink border, ink word). Never a bare
//   word or a glass pill: on a sheet at a partial height those lost their contrast.
// - Save / Done / Add / Log on the right: `.confirmationAction`, the primary key (ink face). Disabled, it goes flat
//   `muted`.
// - Nothing destructive in the bar: Delete is the last row of the sheet's form, in ink (no system red), and asks first
//   when it can't be undone.
// The sheet itself draws on paper (`.presentationBackground(.paper)`), never the system's glass.
// `scripts/check-design.sh` keeps the two placements in here: screens use `EddyCancelItem` and `EddyConfirmItem`.

/// The sheet's left key: Cancel (or Close), a secondary top-bar key.
struct EddyCancelItem: ToolbarContent {
    let title: String
    var identifier: String?
    let action: () -> Void

    init(_ title: String = "Cancel", identifier: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.identifier = identifier
        self.action = action
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(title, action: action)
                .eddyBarKey()
                .modifier(EddyOptionalIdentifier(identifier: identifier))
        }
        .eddyBarKeys()
    }
}

/// The sheet's right key: Save, Done, Add or Log, the primary top-bar key. `isWorking` shows a spinner in its place
/// while the action runs.
struct EddyConfirmItem: ToolbarContent {
    let title: String
    var identifier: String?
    var isEnabled = true
    var isWorking = false
    let action: () -> Void

    init(_ title: String = "Save", identifier: String? = nil, isEnabled: Bool = true, isWorking: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.identifier = identifier
        self.isEnabled = isEnabled
        self.isWorking = isWorking
        self.action = action
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            if isWorking {
                ProgressView()
            } else {
                Button(title, action: action)
                    .eddyBarKey(.primary)
                    .disabled(!isEnabled)
                    .modifier(EddyOptionalIdentifier(identifier: identifier))
            }
        }
        .eddyBarKeys()
    }
}

/// An accessibility identifier when there is one (an empty identifier would hide the default, the title).
private struct EddyOptionalIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}
