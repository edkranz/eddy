import SwiftUI

// MARK: - Sheet and editor top bars

// The one rule for a sheet's (or an editor's) top bar, so every sheet reads the same:
// - Cancel / Close on the left: `.cancellationAction`, a secondary key (`cell` face, ink border, ink word). Never a bare
//   word or a glass pill: on a sheet at a partial height those lost their contrast.
// - Save / Done / Add / Log on the right: `.confirmationAction`, the primary key (ink face). Disabled, it goes flat
//   `muted`.
// - Nothing destructive in the bar: Delete is the last row of the sheet's form, in ink (no system red), and asks first
//   when it can't be undone.
// The sheet itself draws on paper (`eddySheet`, Core/Design/EddyPresentations.swift), never the system's glass.
// Every top-bar key is one of the items in this file: `EddyCancelItem` and `EddyConfirmItem` in a sheet, `EddyBarItem`
// and `EddyBarMenu` for a screen's other keys. The key face (`eddyBarKey`, `eddyBarKeys`) is private to this file, so
// a screen can't build one by hand; `scripts/check-design.sh` keeps the two sheet placements and any ToolbarItem in
// here.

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

/// A screen's top-bar key. With a title and an action it is a button that does one thing: a symbol ("plus") named by
/// its title for VoiceOver, or a short word ("Edit"). Around content of its own (a NavigationLink, a PhotosPicker, the
/// Settings key), every button inside draws as the key; so a sheet the key opens hangs off the screen, not the item,
/// or its buttons would draw as keys too. On the right by
/// default; a tab root's Settings key (`settingsToolbar()`) still comes last. `kind: .primary` for a confirming action
/// outside a sheet's bar (Photos' Compare).
struct EddyBarItem<Content: View>: ToolbarContent {
    var placement: ToolbarItemPlacement = .topBarTrailing
    var kind: EddyButtonKind = .secondary
    let content: Content

    init(placement: ToolbarItemPlacement = .topBarTrailing, kind: EddyButtonKind = .secondary,
         @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.kind = kind
        self.content = content()
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
            content.eddyBarKey(kind)
        }
        .eddyBarKeys()
    }
}

extension EddyBarItem where Content == EddyBarButton {
    init(_ title: String, systemImage: String? = nil, placement: ToolbarItemPlacement = .topBarTrailing,
         kind: EddyButtonKind = .secondary, isEnabled: Bool = true, identifier: String? = nil,
         action: @escaping () -> Void) {
        self.init(placement: placement, kind: kind) {
            EddyBarButton(title: title, systemImage: systemImage, isEnabled: isEnabled, identifier: identifier,
                          action: action)
        }
    }
}

/// A titled `EddyBarItem`'s button.
struct EddyBarButton: View {
    let title: String
    var systemImage: String?
    var isEnabled = true
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Group {
            if let systemImage {
                // A Label: the key shows the symbol (`EddyBarKey` is icon-only), VoiceOver reads the title.
                Button(title, systemImage: systemImage, action: action)
            } else {
                Button(title, action: action)
            }
        }
        .disabled(!isEnabled)
        .eddyIdentifier(identifier)
    }
}

/// A top-bar key on the right that opens a menu: "···" (More) by default, or a symbol such as "plus" for a choice of
/// things to add.
struct EddyBarMenu<Content: View>: ToolbarContent {
    let title: String
    var systemImage: String
    var identifier: String?
    let content: Content

    init(_ title: String = "More", systemImage: String = "ellipsis", identifier: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.identifier = identifier
        self.content = content()
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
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

/// The Edit / Done key for a List in edit mode (EditButton's behaviour, drawn as a key). Goes in an `EddyBarItem`.
struct EddyEditKey: View {
    @Environment(\.editMode) private var editMode

    var body: some View {
        let editing = editMode?.wrappedValue.isEditing == true
        Button(editing ? "Done" : "Edit") {
            withAnimation { editMode?.wrappedValue = editing ? .inactive : .active }
        }
        .eddyBarKey(editing ? .primary : .secondary)
    }
}

// MARK: - Key face

/// The navigation bar's buttons as small ledger keys instead of iOS 26's glass pills: an icon or a short `label` word
/// on a key face (secondary: `cell` with an ink border; primary, for the confirming action: ink). The items put
/// themselves in `eddyBarKeys()` so the bar draws no glass behind them.
private struct EddyBarKeyStyle: ButtonStyle {
    var kind: EddyButtonKind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        EddyBarKey(kind: kind, isPressed: configuration.isPressed) { configuration.label }
    }
}

/// A top-bar key's face around its label; `EddyBarMenu`'s Menu label uses it directly.
private struct EddyBarKey<Label: View>: View {
    var kind: EddyButtonKind = .secondary
    var isPressed = false
    @ViewBuilder var label: Label
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.eddyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let depth = EddyDepthMetrics.keyOffset
        let shift = EddyKeyPress.faceOffset(isPressed: isPressed, depth: depth, reduceMotion: reduceMotion)
        let colors = EddyKeyColors.resolve(kind, palette: palette, isEnabled: isEnabled, isPressed: isPressed,
                                           reduceMotion: reduceMotion, onInverse: false)
        label
            .labelStyle(.iconOnly)
            .font(.eddy(.label, weight: .extraBold))
            .textCase(.uppercase)
            .tracking(EddyTextStyle.label.tracking)
            .lineLimit(1)
            // Glyphs sit at about 15 pt beside 11 pt words.
            .imageScale(.large)
            .padding(.horizontal, 9)
            .frame(minWidth: 32, minHeight: 32)
            // Its own size whatever the bar proposes, so a word never runs past the face.
            .fixedSize()
            .foregroundStyle(colors.foreground)
            .offset(x: shift, y: shift)
            .background {
                EddyKeySurface(face: colors.face, border: colors.border, shadow: colors.shadow,
                               shadowOffset: EddyKeyPress.shadowOffset(isPressed: isPressed, depth: depth,
                                                                       reduceMotion: reduceMotion, isEnabled: isEnabled),
                               faceOffset: shift)
            }
            // Room for the print shadow inside the bar item.
            .padding(.trailing, depth)
            .padding(.bottom, depth)
            .contentShape(Rectangle())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
    }
}

private extension ToolbarContent {
    /// No glass behind these items: they draw as ledger keys (`EddyBarKeyStyle`).
    func eddyBarKeys() -> some ToolbarContent {
        sharedBackgroundVisibility(.hidden)
    }
}

private extension View {
    /// A top-bar button as a ledger key (secondary by default; `.primary` for Save, Done and the like).
    func eddyBarKey(_ kind: EddyButtonKind = .secondary) -> some View {
        buttonStyle(EddyBarKeyStyle(kind: kind))
    }
}
