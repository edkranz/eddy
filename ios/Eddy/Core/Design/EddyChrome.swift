import SwiftUI

// The pieces every screen shares around its content (spec §7): add keys, title-row actions, "···" menus, inputs,
// copyable code, error alerts, permission prompts and period steppers. Each is drawn one way here, so a screen never
// rebuilds one by hand. `scripts/check-design.sh` flags the hand-built versions.

// MARK: - Add key

/// `[+] ADD SET`: the one way to add a row to a card (a set, an exercise, a routine, a plate), as the dashed key.
/// VoiceOver reads the bare title ("Add set").
struct EddyAddButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(Self.marked(title))
        }
        .buttonStyle(.eddyDashed)
        // Its own element, so the label isn't resolved under the style's uppercase text case (as `EddyButton`).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }

    static func marked(_ title: String) -> String {
        "[+] \(title)"
    }
}

// MARK: - Title-row action

/// A card title row's action on the right ("Save as meal", "Show all"): an underlined `label` word in ink. Plain, so
/// in a List card's title row only the words take the tap.
struct EddyHeaderAction: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .eddyText(.label)
            .foregroundStyle(.ink)
            .underline()
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }
}

// MARK: - More menu

/// A card's or a row's own actions behind "···": an ink ellipsis with a 44 pt hit area. (The top bar's is
/// `EddyBarMenu`.)
struct EddyMoreMenu<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String = "More", @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        Menu {
            content
        } label: {
            Image(systemName: "ellipsis")
                .font(.eddy(.headline))
                .foregroundStyle(.ink)
                .frame(width: EddyLayout.minTap, height: EddyLayout.minTap)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

// MARK: - Ledger input

/// A text input as a ledger line: `data` type on the `field` face over a 1 pt `ink2` underline, no rounded box. On an
/// inverse block (the live workout's current set) the face is raised and the text and underline are paper. Give the
/// TextField an `ink2` prompt; the system's placeholder grey is off-palette.
struct EddyLedgerField: ViewModifier {
    @Environment(\.eddyPalette) private var palette
    @Environment(\.eddyOnInverse) private var onInverse

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.eddy(.data))
            .foregroundStyle(onInverse ? palette.inverseFg : palette.ink)
            .padding(.vertical, 6)
            .background(onInverse ? palette.inverseRaised : palette.field)
            .overlay(alignment: .bottom) {
                Rectangle().fill(onInverse ? palette.inverseFg.opacity(0.6) : palette.ink2).frame(height: 1)
            }
    }
}

extension View {
    /// A TextField drawn as a ledger line (`EddyLedgerField`).
    func eddyLedgerField() -> some View {
        modifier(EddyLedgerField())
    }
}

// MARK: - Code block

/// Text to copy or read exactly (a command, a key, a code block in notes): ink on a `cell` block, selectable, with a
/// Copy key under it on the right when there is something to do with it. The key reads "Copied" while `isCopied`.
/// `copyLabel` names what the key copies for VoiceOver ("Copy key", "Copy command") when a screen has more than one.
struct EddyCodeBlock: View {
    let text: AttributedString
    var style: EddyTextStyle = .caption
    var isCopied = false
    var copyLabel: String?
    var textIdentifier: String?
    var copyIdentifier: String?
    var onCopy: (() -> Void)?

    init(_ text: String, style: EddyTextStyle = .caption, isCopied: Bool = false, copyLabel: String? = nil,
         textIdentifier: String? = nil, copyIdentifier: String? = nil, onCopy: (() -> Void)? = nil) {
        self.init(AttributedString(text), style: style, isCopied: isCopied, copyLabel: copyLabel,
                  textIdentifier: textIdentifier, copyIdentifier: copyIdentifier, onCopy: onCopy)
    }

    /// Styled text (a rendered Markdown code block).
    init(_ text: AttributedString, style: EddyTextStyle = .caption, isCopied: Bool = false, copyLabel: String? = nil,
         textIdentifier: String? = nil, copyIdentifier: String? = nil, onCopy: (() -> Void)? = nil) {
        self.text = text
        self.style = style
        self.isCopied = isCopied
        self.copyLabel = copyLabel
        self.textIdentifier = textIdentifier
        self.copyIdentifier = copyIdentifier
        self.onCopy = onCopy
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text(text)
                .eddyText(style)
                .foregroundStyle(.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.cell)
                .eddyIdentifier(textIdentifier)
            if let onCopy {
                EddyButton(isCopied ? "Copied" : "Copy", kind: .secondary, size: .small, fullWidth: false, action: onCopy)
                    .accessibilityLabel(isCopied ? "Copied" : copyLabel ?? "Copy")
                    .eddyIdentifier(copyIdentifier)
            }
        }
    }
}

// MARK: - Error alert

extension View {
    /// The one error alert: `title` ("Couldn’t save"), the message, and OK. Shown while `message` is set; OK clears it.
    func eddyErrorAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: message.isPresent) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
        // Bug reports: the error as the user saw it.
        .onChange(of: message.wrappedValue) { _, shown in
            if let shown { Breadcrumbs.add(.error, "\(title): \(shown)") }
        }
    }
}

// MARK: - Prompt sheet

/// A one-screen ask before an iOS permission prompt (Apple Health, notifications): a 44 pt symbol, the title, why, any
/// notes, then the actions (a primary key over a secondary one, 6 pt apart) at the bottom.
struct EddyPromptSheet<Notes: View, Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    let notes: Notes
    let actions: Actions

    init(systemImage: String, title: String, message: String, @ViewBuilder notes: () -> Notes,
         @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.notes = notes()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            Image(systemName: systemImage)
                .font(.eddyIcon(size: 44, weight: .light))
                .foregroundStyle(.ink)
                .accessibilityHidden(true)
            Text(title)
                .eddyText(.title)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink2)
            notes
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                actions
            }
        }
        .padding(24)
    }
}

extension EddyPromptSheet where Notes == EmptyView {
    init(systemImage: String, title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.init(systemImage: systemImage, title: title, message: message, notes: { EmptyView() }, actions: actions)
    }
}

// MARK: - Period header

/// "‹ October 2026 ›": a period's title between its previous and next keys (History's month, Weekly stats' week).
/// Each chevron is a 44 pt target.
struct EddyPeriodHeader: View {
    let title: String
    let previousLabel: String
    let nextLabel: String
    var titleIdentifier: String?
    var previousIdentifier: String?
    var nextIdentifier: String?
    /// False on the latest period there is (Fuel's today): "›" is disabled.
    var isNextEnabled: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void

    init(_ title: String, previousLabel: String, nextLabel: String, titleIdentifier: String? = nil,
         previousIdentifier: String? = nil, nextIdentifier: String? = nil, isNextEnabled: Bool = true,
         onPrevious: @escaping () -> Void, onNext: @escaping () -> Void) {
        self.title = title
        self.previousLabel = previousLabel
        self.nextLabel = nextLabel
        self.titleIdentifier = titleIdentifier
        self.previousIdentifier = previousIdentifier
        self.nextIdentifier = nextIdentifier
        self.isNextEnabled = isNextEnabled
        self.onPrevious = onPrevious
        self.onNext = onNext
    }

    var body: some View {
        HStack(spacing: 0) {
            chevron("chevron.left", label: previousLabel, identifier: previousIdentifier, isEnabled: true, action: onPrevious)
            Spacer(minLength: 8)
            Text(title)
                .font(.eddy(.headline))
                .multilineTextAlignment(.center)
                .eddyIdentifier(titleIdentifier)
            Spacer(minLength: 8)
            chevron("chevron.right", label: nextLabel, identifier: nextIdentifier, isEnabled: isNextEnabled, action: onNext)
        }
    }

    private func chevron(_ systemImage: String, label: String, identifier: String?, isEnabled: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(isEnabled ? EddyToken.ink : EddyToken.ink2)
                .frame(width: EddyLayout.minTap, height: EddyLayout.minTap)
                .contentShape(Rectangle())
        }
        // Plain: in a List row each key takes its own tap, not the row's.
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .eddyIdentifier(identifier)
    }
}

// MARK: - Identifiers

/// An accessibility identifier when there is one (an empty identifier would hide the default, the title).
struct EddyOptionalIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

extension View {
    /// `accessibilityIdentifier` when `identifier` is set.
    func eddyIdentifier(_ identifier: String?) -> some View {
        modifier(EddyOptionalIdentifier(identifier: identifier))
    }
}
