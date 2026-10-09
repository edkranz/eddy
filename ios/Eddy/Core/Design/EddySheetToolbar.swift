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
// `scripts/check-design.sh` keeps the two placements in here: screens use `EddyCancelItem` and `EddyConfirmItem`, and
// for their other top-bar keys `EddyBarItem` and `EddyBarMenu` (below).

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
                .eddyIdentifier(identifier)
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
                    .eddyIdentifier(identifier)
            }
        }
        .eddyBarKeys()
    }
}

// MARK: - Screen top-bar keys

/// A top-bar key that does one thing: a symbol ("plus") named by its title for VoiceOver, or a short word ("Edit").
/// On the right by default; a tab root's Settings key (`settingsToolbar()`) still comes last. `kind: .primary` for a
/// confirming action outside a sheet's bar (Photos' Compare).
struct EddyBarItem: ToolbarContent {
    let title: String
    var systemImage: String?
    var placement: ToolbarItemPlacement = .topBarTrailing
    var kind: EddyButtonKind = .secondary
    var isEnabled = true
    var identifier: String?
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, placement: ToolbarItemPlacement = .topBarTrailing,
         kind: EddyButtonKind = .secondary, isEnabled: Bool = true, identifier: String? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.placement = placement
        self.kind = kind
        self.isEnabled = isEnabled
        self.identifier = identifier
        self.action = action
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
            Group {
                if let systemImage {
                    // A Label: the key shows the symbol (`EddyBarKey` is icon-only), VoiceOver reads the title.
                    Button(title, systemImage: systemImage, action: action)
                } else {
                    Button(title, action: action)
                }
            }
            .eddyBarKey(kind)
            .disabled(!isEnabled)
            .eddyIdentifier(identifier)
        }
        .eddyBarKeys()
    }
}

/// A top-bar key that opens a menu: "···" (More) by default, or a symbol such as "plus" for a choice of things to add.
struct EddyBarMenu<Content: View>: ToolbarContent {
    let title: String
    var systemImage: String
    var placement: ToolbarItemPlacement
    var identifier: String?
    let content: Content

    init(_ title: String = "More", systemImage: String = "ellipsis", placement: ToolbarItemPlacement = .topBarTrailing,
         identifier: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.placement = placement
        self.identifier = identifier
        self.content = content()
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
            Menu {
                content
            } label: {
                // An Image, not a Label: the bar draws a Menu whose label holds a Label as its own glyph, without the
                // key face. VoiceOver reads the title from `accessibilityLabel`.
                EddyBarKey { Image(systemName: systemImage) }
            }
            .accessibilityLabel(title)
            .eddyIdentifier(identifier)
        }
        .eddyBarKeys()
    }
}
