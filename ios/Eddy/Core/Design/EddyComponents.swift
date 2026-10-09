import Charts
import SwiftUI

// Grey Ledger components (spec §7) with the Ledger depth pass (§14): sections are cards on a deeper paper, pressable
// things are keys with a hard offset print shadow. Corners are pieces of card (`EddyRadius`, ≤ 3 pt); every shadow is
// static.

extension EnvironmentValues {
    /// True inside an inverse block (the live workout's current set): inputs and glyphs draw in `inverseFg`.
    @Entry var eddyOnInverse: Bool = false
}

// MARK: - Rules

/// A line: `rule` (section hairline), `hairline` (between two rows: `EddyRowStack` draws it in cards, and a List card
/// group's separators take the same `hairline` token), `dotted` (summary grid dividers, never between rows) or `frame`
/// (1 pt ink, above the rest panel). Hairlines are one device pixel; Increase Contrast makes them 1 pt and dotted rules
/// solid.
struct EddyRule: View {
    enum Kind: Sendable {
        case rule, hairline, dotted, frame
    }

    var kind: Kind = .rule
    var axis: Axis = .horizontal

    init(_ kind: Kind = .rule, axis: Axis = .horizontal) {
        self.kind = kind
        self.axis = axis
    }

    @Environment(\.eddyPalette) private var palette
    @Environment(\.displayScale) private var displayScale

    private var thickness: CGFloat {
        switch kind {
        case .frame: EddyStroke.frame
        case .dotted: 1
        case .rule, .hairline: palette.increasedContrast ? EddyStroke.contrastHairline : 1 / max(displayScale, 1)
        }
    }

    private var color: Color {
        switch kind {
        case .rule: palette.rule
        case .hairline: palette.hairline
        case .dotted: palette.increasedContrast ? palette.ink2 : palette.dotted
        case .frame: palette.ink
        }
    }

    var body: some View {
        Group {
            if kind == .dotted && !palette.increasedContrast {
                EddyLineShape(axis: axis)
                    .stroke(color, style: StrokeStyle(lineWidth: 1, dash: [1, 2]))
            } else {
                Rectangle().fill(color)
            }
        }
        .frame(width: axis == .vertical ? thickness : nil, height: axis == .horizontal ? thickness : nil)
        .accessibilityHidden(true)
    }
}

/// A straight line through the middle of its frame.
struct EddyLineShape: Shape {
    var axis: Axis = .horizontal

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if axis == .horizontal {
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        } else {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
        return path
    }
}

// MARK: - Buttons (§7.1, §7.2)

enum EddyButtonKind: Sendable {
    /// Inverse ink block: the one primary action of a region.
    case primary
    /// 1 pt ink outline.
    case secondary
}

enum EddyButtonSize: Sendable {
    /// 44 pt tall.
    case regular
    /// Top-bar size: an 11 pt label with 6 × 10 padding, still a 44 pt hit area.
    case small
}

/// The keys: primary is a solid ink face over a hard 2 pt offset print shadow, secondary a `cell` face with a 1.5 pt
/// ink border over the same offset. Pressed, the face drops onto its shadow (Reduce Motion: it darkens instead).
/// Disabled keys are flat: primary `muted`, secondary a `muted` border. On an inverse block (the rest card) the faces
/// flip: primary is the light sheet, secondary a raised ink face.
struct EddyButtonStyle: ButtonStyle {
    var kind: EddyButtonKind = .primary
    var size: EddyButtonSize = .regular
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        EddyButtonBody(label: configuration.label, isPressed: configuration.isPressed, kind: kind, size: size,
                       fullWidth: fullWidth)
    }
}

/// A key's colours for its kind, state and surroundings (pure, so tests can check them).
struct EddyKeyColors: Equatable {
    var face: Color
    var border: Color?
    var shadow: Color
    var foreground: Color

    static func resolve(_ kind: EddyButtonKind, palette: EddyPalette, isEnabled: Bool, isPressed: Bool,
                        reduceMotion: Bool, onInverse: Bool) -> EddyKeyColors {
        let darken = EddyKeyPress.darkensFace(isPressed: isPressed, reduceMotion: reduceMotion)
        switch (kind, onInverse) {
        case (.primary, false):
            return EddyKeyColors(face: !isEnabled ? palette.muted : darken ? palette.ink2 : palette.inverseBg,
                                 border: nil, shadow: palette.keyShadow, foreground: palette.inverseFg)
        case (.secondary, false):
            return EddyKeyColors(face: darken ? palette.hairline : palette.cell,
                                 border: isEnabled ? palette.keyEdge : palette.muted, shadow: palette.keyEdge,
                                 foreground: isEnabled ? palette.ink : palette.ink2)
        case (.primary, true):
            return EddyKeyColors(face: !isEnabled ? palette.muted : darken ? palette.cell : palette.inverseFg,
                                 border: nil, shadow: palette.keyShadow, foreground: palette.ink)
        case (.secondary, true):
            return EddyKeyColors(face: darken ? palette.muted : palette.inverseRaised, border: palette.muted,
                                 shadow: palette.inverseKeyShadow,
                                 foreground: isEnabled ? palette.inverseFg : palette.muted)
        }
    }
}

private struct EddyButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let kind: EddyButtonKind
    let size: EddyButtonSize
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.eddyPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.eddyButtonFillsHeight) private var fillsHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.eddyOnInverse) private var onInverse

    var body: some View {
        let small = size == .small
        let depth = EddyDepthMetrics.keyOffset
        let shift = EddyKeyPress.faceOffset(isPressed: isPressed, depth: depth, reduceMotion: reduceMotion)
        let colors = EddyKeyColors.resolve(kind, palette: palette, isEnabled: isEnabled, isPressed: isPressed,
                                           reduceMotion: reduceMotion, onInverse: onInverse)
        label
            .eddyText(small ? .label : .button, weight: .extraBold)
            // Accessibility sizes: a label may take a second line rather than be cut off.
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, small ? 10 : 14)
            .padding(.vertical, small ? 7 : 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: small ? nil : EddyLayout.minTap,
                   maxHeight: fillsHeight ? .infinity : nil)
            .foregroundStyle(colors.foreground)
            .offset(x: shift, y: shift)
            .background {
                EddyKeySurface(face: colors.face, border: colors.border, shadow: colors.shadow,
                               shadowOffset: EddyKeyPress.shadowOffset(isPressed: isPressed, depth: depth,
                                                                       reduceMotion: reduceMotion, isEnabled: isEnabled),
                               faceOffset: shift)
            }
            .frame(minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
    }
}

/// `[+] ADD SET`: a dashed outline key with `ink2` text, for adding a row inside a card. Pressed, it fills `cell`.
struct EddyDashedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        EddyDashedBody(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct EddyDashedBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        label
            .eddyText(.label)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(palette.ink2)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background {
                EddyKeySurface(face: isPressed ? palette.cell : Color.clear, border: palette.dotted, borderWidth: 1.5,
                               dashed: true)
            }
            .frame(minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == EddyButtonStyle {
    /// The inverse ink block.
    static var eddyPrimary: EddyButtonStyle { EddyButtonStyle(kind: .primary) }
    /// The 1 pt ink outline.
    static var eddySecondary: EddyButtonStyle { EddyButtonStyle(kind: .secondary) }

    static func eddy(_ kind: EddyButtonKind, size: EddyButtonSize = .regular, fullWidth: Bool = false) -> EddyButtonStyle {
        EddyButtonStyle(kind: kind, size: size, fullWidth: fullWidth)
    }
}

extension ButtonStyle where Self == EddyDashedButtonStyle {
    /// The dashed `[+] ADD …` key.
    static var eddyDashed: EddyDashedButtonStyle { EddyDashedButtonStyle() }
}

/// A text button written `[ START ]` (`[SKIP]` when small). VoiceOver reads the bare word. `isWorking` shows a
/// spinner in place of the word, at the same size, and takes no taps while the action runs.
struct EddyButton: View {
    let title: String
    var kind: EddyButtonKind = .primary
    var size: EddyButtonSize = .regular
    var fullWidth = true
    var isWorking = false
    let action: () -> Void
    @Environment(\.eddyPalette) private var palette
    @Environment(\.eddyOnInverse) private var onInverse

    init(_ title: String, kind: EddyButtonKind = .primary, size: EddyButtonSize = .regular, fullWidth: Bool = true,
         isWorking: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.size = size
        self.fullWidth = fullWidth
        self.isWorking = isWorking
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(Self.bracketed(title, size: size))
                .opacity(isWorking ? 0 : 1)
                .overlay {
                    if isWorking {
                        // The disabled key's label colour.
                        ProgressView()
                            .tint(EddyKeyColors.resolve(kind, palette: palette, isEnabled: false, isPressed: false,
                                                        reduceMotion: false, onInverse: onInverse).foreground)
                    }
                }
        }
        .buttonStyle(EddyButtonStyle(kind: kind, size: size, fullWidth: fullWidth))
        // Its own element, so the label isn't resolved under the style's uppercase text case ("ADD" read as letters).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        // After the element is made, so VoiceOver reads it dimmed while it works (before, the new element dropped it).
        .disabled(isWorking)
    }

    static func bracketed(_ title: String, size: EddyButtonSize = .regular) -> String {
        size == .small ? "[\(title)]" : "[ \(title) ]"
    }
}

extension EnvironmentValues {
    /// Inside `EddyButtonPair`: a button stretches to the pair's height, so a two-line label's neighbour matches it.
    @Entry var eddyButtonFillsHeight: Bool = false
}

/// A primary and a secondary button side by side, 1.5fr / 1fr with a 6 pt gap (§7.2). The row is as tall as its
/// taller button; at accessibility text sizes the buttons stack, full width.
struct EddyButtonPair<Primary: View, Secondary: View>: View {
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                primary
                secondary
            }
        } else {
            EddySplitRow(spacing: 6, fractions: [0.6, 0.4]) {
                primary
                secondary
            }
            .environment(\.eddyButtonFillsHeight, true)
        }
    }
}

/// Lays its subviews out side by side, each taking its fraction of the width after the gaps, all as tall as the
/// tallest.
struct EddySplitRow: Layout {
    var spacing: CGFloat
    var fractions: [CGFloat]

    private func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
        let inner = max(0, total - spacing * CGFloat(max(count - 1, 0)))
        return (0..<count).map { inner * (fractions.indices.contains($0) ? fractions[$0] : 0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
            + spacing * CGFloat(max(subviews.count - 1, 0))
        let width = proposal.width ?? ideal
        let heights = zip(subviews, widths(width, count: subviews.count)).map { subview, w in
            subview.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width, count: subviews.count)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

// MARK: - Checkbox (§7.3)

/// The tappable checkbox key: a 26 pt `cell` box with a 1.5 pt ink border over a hard offset print shadow. Checked
/// fills `check` green with a `checkMark` tick that draws in; unchecking reverses it. Pressed, the box drops onto its
/// shadow. The box has a 44 pt hit area; the GTG variant is a 44 pt box with its caption ("+4") inside. Reduce Motion
/// swaps the colour instantly with no pop, draw or drop. VoiceOver: "Set 2, not done", button.
struct EddyCheckbox: View {
    enum Variant: Sendable {
        /// 26 pt, for set rows.
        case regular
        /// 44 pt, the GTG tick.
        case large
    }

    let isOn: Bool
    var variant: Variant = .regular
    /// Drawn on an inverse row (the current set): the empty border is `inverseFg`.
    var onInverse = false
    /// Under the GTG tick: "+4".
    var caption: String?
    /// What VoiceOver names it ("Set 2").
    let label: String
    /// Read after the label; defaults to "done" / "not done". Empty reads no value (the GTG tick, a repeatable action).
    var value: String?
    let action: () -> Void

    @State private var drawn: CGFloat
    @State private var pop: CGFloat = 1
    /// The check's pop; cancelled when the box is unchecked before it ends.
    @State private var popTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isOn: Bool, variant: Variant = .regular, onInverse: Bool = false, caption: String? = nil, label: String,
         value: String? = nil, action: @escaping () -> Void) {
        self.isOn = isOn
        self.variant = variant
        self.onInverse = onInverse
        self.caption = caption
        self.label = label
        self.value = value
        self.action = action
        _drawn = State(initialValue: isOn ? 1 : 0)
    }

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(EddyCheckboxStyle(isOn: isOn, variant: variant, onInverse: onInverse, caption: caption,
                                       drawn: drawn, pop: pop, animatesFill: !reduceMotion))
        .onChange(of: isOn) { _, on in animate(to: on) }
        .onDisappear { popTask?.cancel() }
        .accessibilityLabel(label)
        // The value carries the state; a Selected trait as well would make VoiceOver say it twice.
        .accessibilityValue(Self.spokenValue(isOn: isOn, value: value))
    }

    static func spokenValue(isOn: Bool, value: String?) -> String {
        value ?? (isOn ? "done" : "not done")
    }

    /// Checked: the fill pops 0.86 → 1.09 → 1.0 over 300 ms while the tick draws in 220 ms. Unchecked: the tick
    /// undraws. Reduce Motion: instant.
    private func animate(to on: Bool) {
        popTask?.cancel()
        popTask = nil
        guard !reduceMotion else {
            drawn = on ? 1 : 0
            pop = 1
            return
        }
        if on {
            withAnimation(.easeIn(duration: 0.06)) { pop = 0.86 }
            withAnimation(.easeOut(duration: 0.22).delay(0.06)) { drawn = 1 }
            popTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.14)) { pop = 1.09 }
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.10)) { pop = 1 }
            }
        } else {
            withAnimation(.easeIn(duration: 0.16)) { drawn = 0 }
            pop = 1
        }
    }
}

private struct EddyCheckboxStyle: ButtonStyle {
    let isOn: Bool
    let variant: EddyCheckbox.Variant
    let onInverse: Bool
    let caption: String?
    let drawn: CGFloat
    let pop: CGFloat
    let animatesFill: Bool

    func makeBody(configuration: Configuration) -> some View {
        EddyCheckboxBox(isOn: isOn, isPressed: configuration.isPressed, variant: variant, onInverse: onInverse,
                        caption: caption, drawn: drawn, pop: pop, animatesFill: animatesFill)
    }
}

/// The drawn box, without the button. (The Live Activities draw their own `CheckedBox`: this file is app-only.)
struct EddyCheckboxBox: View {
    let isOn: Bool
    var isPressed = false
    var variant: EddyCheckbox.Variant = .regular
    var onInverse = false
    var caption: String?
    var drawn: CGFloat = 1
    var pop: CGFloat = 1
    var animatesFill = true
    @Environment(\.eddyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func side(_ variant: EddyCheckbox.Variant) -> CGFloat { variant == .large ? 44 : 26 }

    var body: some View {
        box
            .frame(minWidth: EddyLayout.minTap, minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
    }

    private var box: some View {
        let depth = EddyDepthMetrics.keyOffset
        let still = reduceMotion || !animatesFill
        let shift = EddyKeyPress.faceOffset(isPressed: isPressed, depth: depth, reduceMotion: still)
        let darken = EddyKeyPress.darkensFace(isPressed: isPressed, reduceMotion: still) && !isOn
        let face: Color = isOn ? palette.check : darken ? palette.hairline : onInverse ? palette.inverseRaised : palette.cell
        let border: Color = isOn ? palette.check : onInverse ? palette.inverseFg : palette.keyEdge
        let shadow: Color = isOn ? palette.checkShadow : onInverse ? palette.inverseKeyShadow : palette.keyEdge
        let side = Self.side(variant)
        return ZStack {
            EddyKeySurface(face: face, border: border, shadow: shadow,
                           shadowOffset: EddyKeyPress.shadowOffset(isPressed: isPressed, depth: depth,
                                                                   reduceMotion: still, isEnabled: true),
                           faceOffset: shift)
            Group {
                if let caption, variant == .large {
                    // The GTG tick's reps sit inside the empty box and give way to the tick.
                    Text(caption)
                        .eddyText(.label)
                        .foregroundStyle(onInverse ? palette.inverseFg : palette.ink)
                        .opacity(1 - drawn)
                }
                EddyCheckShape()
                    .trim(from: 0, to: drawn)
                    .stroke(palette.checkMark, style: StrokeStyle(lineWidth: variant == .large ? 2.8 : EddyStroke.checkMark,
                                                                  lineCap: .square, lineJoin: .miter))
                    .padding(variant == .large ? 9 : 4)
            }
            .offset(x: shift, y: shift)
        }
        .frame(width: side, height: side)
        .scaleEffect(pop)
        .animation(animatesFill ? .easeOut(duration: 0.16) : nil, value: isOn)
        .animation(animatesFill ? .easeOut(duration: 0.08) : nil, value: isPressed)
    }
}

// MARK: - Gauge (§7.4)

/// 20 cells with 1 pt gaps, 9 pt tall: `round(pct / 5)` filled. Filled cells are ink, or the recovery colour when
/// `fill` is given. The optional 90% tick runs 3 pt above and below. Always shown next to the printed number.
struct EddyGauge: View {
    static let cells = 20

    /// 0…100.
    let percent: Double
    /// The filled cells' colour (the recovery ramp); nil is ink.
    var fill: Color?
    var showsTarget = false
    @Environment(\.eddyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func filledCells(_ percent: Double) -> Int {
        let p = percent.isFinite ? min(max(percent, 0), 100) : 0
        return Int((p / 5).rounded())
    }

    var body: some View {
        let filled = Self.filledCells(percent)
        HStack(spacing: 1) {
            ForEach(0..<Self.cells, id: \.self) { index in
                Rectangle().fill(index < filled ? (fill ?? palette.ink) : palette.cell)
            }
        }
        .frame(height: 9)
        .overlay(alignment: .leading) {
            if showsTarget {
                GeometryReader { geo in
                    Rectangle().fill(palette.ink)
                        .frame(width: 1, height: 15)
                        .offset(x: geo.size.width * 0.9 - 0.5, y: -3)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: filled)
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(Int(percent.isFinite ? percent.rounded() : 0)) percent")
    }
}

/// The 8 pt recovery square before a count or a percentage.
struct EddyRampSquare: View {
    let color: Color

    var body: some View {
        Rectangle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

// MARK: - Sections (§7.5)

/// A section of a scrolling screen, drawn as a card (Ledger depth): the `label` row in `ink2` (meta or a status tag on
/// the right), then the content 10 pt below, 12 pt inside a card 12 pt from the screen edges, 10 pt above the next.
struct EddySection<Content: View, Trailing: View>: View {
    let title: String?
    let content: Content
    let trailing: Trailing

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        EddyCard(title, content: { content }, trailing: { trailing })
            .padding(.horizontal, EddyLayout.cardMargin)
            .padding(.bottom, EddyLayout.cardGap)
    }
}

/// A card: an optional `label` title row (in `ink2`, with meta or a tag on the right) over its content, on the card
/// sheet. `EddySection` places one on a scrolling screen.
struct EddyCard<Content: View, Trailing: View>: View {
    let title: String?
    var padding: CGFloat = EddyLayout.cardPad
    let content: Content
    let trailing: Trailing

    init(_ title: String? = nil, padding: CGFloat = EddyLayout.cardPad, @ViewBuilder content: () -> Content,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.padding = padding
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
            if let title {
                // The same title row as a List card group's, so a card reads the same in a List and on a screen.
                EddyListHeader(title) { trailing }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .eddyCard(padding: padding)
    }
}

extension EddyCard where Trailing == EmptyView {
    init(_ title: String? = nil, padding: CGFloat = EddyLayout.cardPad, @ViewBuilder content: () -> Content) {
        self.init(title, padding: padding, content: content, trailing: { EmptyView() })
    }
}

extension EddySection where Trailing == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, trailing: { EmptyView() })
    }
}

/// A List section in Grey Ledger: the same card as `EddyCard`, drawn across the List's rows so the List keeps its
/// swipe actions, reordering, editing and lazy rows. The `label` title sits inside the card's top like a card's title
/// row, the rows are the card's middle (hairline rules between them) and a thin closing row ends it with the print edge
/// and shadow; a `caption` footer in `ink2` follows under the card.
struct EddyListSection<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        Section {
            EddyCardTopRow(titled: Header.self != EmptyView.self) { header }
            // The List's minimum row height is 0 for the closing rows; content rows keep the system's.
            Group { content }
                .frame(minHeight: EddyListMetrics.rowContentMinHeight)
        }
        .eddyRows()
        // The closing row is a section of its own: the system draws a row's bottom separator unless that row hides
        // it, and only the section knows its last row. A section's last row has no separator (`eddyRows`).
        // A styled EmptyView is no longer an EmptyView: SwiftUI would reserve footer space under every section.
        if Footer.self == EmptyView.self {
            Section {
                EddyCardBottomRow()
            }
            .listSectionSeparator(.hidden)
        } else {
            // Not the List's own footer: a plain List drew it on an opaque system (white) background over the card's
            // bottom. The closing row carries it instead, as a note tucked under the card (`EddyNoteSurface`).
            Section {
                EddyCardBottomRow {
                    footer
                        .font(.eddy(.caption))
                        .foregroundStyle(.ink2)
                        .textCase(nil)
                }
            }
            .listSectionSeparator(.hidden)
        }
    }
}

extension EnvironmentValues {
    /// True in a card group's title row: a header drawn there needs no paper behind it (`eddyHeaderBackground`).
    @Entry var eddyInCardTitle: Bool = false
}

/// A card group's first row: the gap to the card above, then the card's top (`EddyCardPiece.top`) with the title
/// `cardPad` inside it, like `EddyCard`'s title row. Untitled, just the closed top edge.
struct EddyCardTopRow<Title: View>: View {
    var titled: Bool
    @ViewBuilder var title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if titled {
                // On the title, so an optional title that is absent (`if let …`) leaves no space.
                title
                    .padding(.top, EddyLayout.cardPad - EddyRadius.card)
                    .environment(\.eddyInCardTitle, true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, EddyLayout.cardGap + EddyRadius.card)
        .listRowInsets(EdgeInsets(top: 0, leading: EddyLayout.cardPad, bottom: 0, trailing: EddyLayout.cardPad))
        .listRowBackground(EddyCardPiece(position: .top, gapAbove: EddyLayout.cardGap))
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!titled)
    }
}

/// A card group's last row: the card's closing edge, its print and its shadow (`EddyCardPiece.bottom`), and the
/// section's footer, if any, as a note under the card (`EddyNoteSurface`) with its text in line with the card's.
struct EddyCardBottomRow<Note: View>: View {
    @ViewBuilder var note: Note

    var body: some View {
        if Note.self == EmptyView.self {
            Color.clear
                .frame(height: EddyRadius.card)
                .listRowInsets(EdgeInsets())
                .listRowBackground(EddyCardPiece(position: .bottom))
                .listRowSeparator(.hidden)
                .accessibilityHidden(true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: EddyRadius.card).accessibilityHidden(true)
                note
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, EddyLayout.cardPad)
                    .padding(.vertical, 8)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(
                // The note first, so the card's bottom piece (and its shadow) lies over its top.
                ZStack(alignment: .top) {
                    EddyNoteSurface()
                    EddyCardPiece(position: .bottom).frame(height: EddyRadius.card)
                }
            )
            .listRowSeparator(.hidden)
        }
    }
}

extension EddyCardBottomRow where Note == EmptyView {
    init() {
        self.init { EmptyView() }
    }
}

extension EddyListSection where Header == EddyListHeader<EmptyView>, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EddyListHeader(title) }, footer: { EmptyView() })
    }
}

extension EddyListSection where Header == EddyListHeader<EmptyView> {
    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EddyListHeader(title) }, footer: footer)
    }
}

extension EddyListSection where Footer == EmptyView {
    /// A titled card with meta or an action on the right of its title row (`EddyHeaderAction`), as on `EddyCard`.
    init<Trailing: View>(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing)
    where Header == EddyListHeader<Trailing> {
        let trailing = trailing()
        self.init(content: content, header: { EddyListHeader(title) { trailing } }, footer: { EmptyView() })
    }
}

extension EddyListSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension EddyListSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension EddyListSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

/// A card's title row: the `label` in `ink2`, with meta or an action on the right. A List card group's title
/// (`EddyListSection`) and `EddyCard`'s title row alike.
struct EddyListHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .eddyText(.label)
                .foregroundStyle(.ink2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EddyListHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// Paper behind a pinned List section header (the live workout's superset labels). `.eddyList()` lists are plain, so
/// their section headers pin to the top while rows scroll under them; without a fill the rows would show through. The
/// fill runs past the header's insets to the List's edges (the card column; `eddyCardColumn` puts paper either side).
/// Nothing inside a card's title row (`EddyListSection`), which is a row and doesn't pin.
struct EddyHeaderBackground: ViewModifier {
    @Environment(\.eddyPalette) private var palette
    @Environment(\.eddyInCardTitle) private var inCardTitle

    func body(content: Content) -> some View {
        content.background {
            if !inCardTitle {
                Rectangle().fill(palette.paper).padding(.horizontal, -EddyLayout.gutter * 2)
            }
        }
    }
}

extension View {
    /// Paper behind a section header that may pin over scrolling rows.
    func eddyHeaderBackground() -> some View {
        modifier(EddyHeaderBackground())
    }
}

// MARK: - Summary grid (§7.6)

struct EddySummaryItem: Identifiable {
    let key: String
    let value: String
    var unit: String?
    /// The 8 pt ramp square (recovery values only).
    var square: Color?
    var identifier: String?
    /// A filter tile's state (Body → Recovery's bands): inverse while on, like an active chip. Nil when not a toggle.
    var isSelected: Bool?
    /// The tile's tap: a filter toggle, or a link (a "›" after the key) when `isSelected` is nil.
    var action: (() -> Void)?
    var id: String { key }
}

/// Stat tiles (Ledger depth): a 2 × 2 grid or a row, each value its own small card, 8 pt apart; key in `micro` `ink2`,
/// value in `stat`, unit in `caption` `ink2`.
struct EddySummaryGrid: View {
    let items: [EddySummaryItem]
    var columns = 2

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: max(columns, 1)).map { start in
            Array(items[start..<min(start + columns, items.count)])
        }
        VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    ForEach(row) { item in EddyTile(item: item) }
                    if row.count < columns {
                        ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One stat tile: a small card with the key over the value. With an action it is a button: a selected filter tile
/// turns inverse (ink face, paper text, as an active chip).
struct EddyTile: View {
    let item: EddySummaryItem
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        if let action = item.action {
            Button(action: action) { face }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.isSelected == true ? .isSelected : [])
                .accessibilityIdentifier(item.identifier ?? "summary-\(item.key)")
        } else {
            face.accessibilityIdentifier(item.identifier ?? "summary-\(item.key)")
        }
    }

    private var face: some View {
        let on = item.isSelected == true
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(item.key).eddyText(.micro).lineLimit(1).minimumScaleFactor(0.8)
                if item.action != nil && item.isSelected == nil {
                    Spacer(minLength: 0)
                    EddyChevron(size: 9)
                }
            }
            .foregroundStyle(on ? palette.inverseFg : palette.ink2)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if let square = item.square { EddyRampSquare(color: square) }
                Text(item.value).eddyText(.stat).lineLimit(1).minimumScaleFactor(0.6)
                if let unit = item.unit {
                    Text(unit).eddyText(.caption).foregroundStyle(on ? palette.inverseFg : palette.ink2).lineLimit(1)
                }
            }
            .foregroundStyle(on ? palette.inverseFg : palette.ink)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { EddyCardSurface(fill: on ? palette.inverseBg : nil, edge: on ? palette.inverseBg : nil) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Status tag and warnings (§7.11)

/// PLANNED, IN PROGRESS: inverse `micro`. DONE: `check` green with a tick. SKIPPED (and CUSTOM): outlined.
struct EddyStatusTag: View {
    enum Tone: Sendable {
        case ink, outlined, done
    }

    let text: String
    var tone: Tone = .ink
    @Environment(\.eddyPalette) private var palette

    init(text: String, tone: Tone = .ink) {
        self.text = text
        self.tone = tone
    }

    init(text: String, outlined: Bool) {
        self.init(text: text, tone: outlined ? .outlined : .ink)
    }

    var body: some View {
        HStack(spacing: 4) {
            if tone == .done {
                EddyCheckShape()
                    .stroke(palette.checkMark, style: StrokeStyle(lineWidth: 1.6, lineCap: .square, lineJoin: .miter))
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
            }
            Text(text).eddyText(.micro).lineLimit(1)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .foregroundStyle(foreground)
        .background {
            let shape = RoundedRectangle(cornerRadius: EddyRadius.tag, style: .continuous)
            switch tone {
            case .ink: shape.fill(palette.inverseBg)
            case .done: shape.fill(palette.check)
            case .outlined: shape.strokeBorder(palette.ink, lineWidth: EddyStroke.frame)
            }
        }
    }

    private var foreground: Color {
        switch tone {
        case .ink: palette.inverseFg
        case .done: palette.checkMark
        case .outlined: palette.ink
        }
    }
}

/// A warning: `body` ink after a `!` in a 1 pt square. No orange.
struct EddyWarning: View {
    let text: String
    var style: EddyTextStyle = .body

    init(_ text: String, style: EddyTextStyle = .body) {
        self.text = text
        self.style = style
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            EddyBang()
            Text(text).eddyText(style).foregroundStyle(.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Warning: \(text)")
    }
}

/// The `!` in a 1 pt square, 14 pt at the default text size and growing with its glyph.
struct EddyBang: View {
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 14

    var body: some View {
        Text("!")
            .font(.eddy(.caption, weight: .extraBold))
            .frame(width: side, height: side)
            .overlay { Rectangle().strokeBorder(.ink, lineWidth: EddyStroke.frame) }
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            .accessibilityHidden(true)
    }
}

// MARK: - Chips (§7.9)

/// A segmented choice as chips (keys): inactive chips are `cell` faces with a `cardEdge` border and `ink2` text, the
/// active chip is an ink key; both print a small offset shadow. Each has a 44 pt hit area.
struct EddyChips<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { option in
                EddyChip(title: title(option), isSelected: option == selection) { selection = option }
            }
        }
    }
}

struct EddyChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(EddyChipStyle(isSelected: isSelected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A chip key, also for menus that look like chips (the library's filters).
struct EddyChipStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        EddyChipBody(label: configuration.label, isSelected: isSelected, isPressed: configuration.isPressed)
    }
}

/// A chip's face. Usable directly as a `Menu` label (no press state there).
struct EddyChipBody<Label: View>: View {
    let label: Label
    var isSelected = false
    var isPressed = false
    @Environment(\.eddyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let depth = EddyDepthMetrics.chipOffset
        let shift = EddyKeyPress.faceOffset(isPressed: isPressed, depth: depth, reduceMotion: reduceMotion)
        let darken = EddyKeyPress.darkensFace(isPressed: isPressed, reduceMotion: reduceMotion)
        label
            .eddyText(.label)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? palette.inverseFg : palette.ink)
            .offset(x: shift, y: shift)
            .background {
                EddyKeySurface(face: isSelected ? (darken ? palette.ink2 : palette.inverseBg)
                                   : (darken ? palette.hairline : palette.cell),
                               border: isSelected ? nil : palette.cardEdge, borderWidth: 1,
                               shadow: isSelected ? palette.keyShadow : palette.cardPrint,
                               shadowOffset: EddyKeyPress.shadowOffset(isPressed: isPressed, depth: depth,
                                                                       reduceMotion: reduceMotion, isEnabled: true),
                               faceOffset: shift)
            }
            // A 44 × 44 pt target even for a one-letter chip (the GTG editor's weekdays).
            .frame(minWidth: EddyLayout.minTap, minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
    }
}

/// A key around arbitrary content (a saved meal's name and grams): the chip's `cell` face, edge and small offset
/// shadow, with no text styling of its own.
struct EddyTileKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        EddyTileKeyBody(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct EddyTileKeyBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.eddyPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let depth = EddyDepthMetrics.chipOffset
        let shift = EddyKeyPress.faceOffset(isPressed: isPressed, depth: depth, reduceMotion: reduceMotion)
        label
            .offset(x: shift, y: shift)
            .background {
                EddyKeySurface(face: EddyKeyPress.darkensFace(isPressed: isPressed, reduceMotion: reduceMotion)
                                   ? palette.hairline : palette.cell,
                               border: palette.cardEdge, borderWidth: 1, shadow: palette.cardPrint,
                               shadowOffset: EddyKeyPress.shadowOffset(isPressed: isPressed, depth: depth,
                                                                       reduceMotion: reduceMotion, isEnabled: true),
                               faceOffset: shift)
            }
            .contentShape(Rectangle())
    }
}

// MARK: - Top-bar keys

/// The navigation bar's buttons as small ledger keys instead of iOS 26's glass pills: an icon or a short `label` word
/// on a key face (secondary: `cell` with an ink border; primary, for the confirming action: ink). Put the items in
/// `.eddyBarKeys()` so the bar draws no glass behind them.
struct EddyBarKeyStyle: ButtonStyle {
    var kind: EddyButtonKind = .secondary

    func makeBody(configuration: Configuration) -> some View {
        EddyBarKey(kind: kind, isPressed: configuration.isPressed) { configuration.label }
    }
}

/// A top-bar key's face around its label; a Menu or PhotosPicker label uses it directly.
struct EddyBarKey<Label: View>: View {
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

/// The Edit / Done key for a List in edit mode (EditButton's behaviour, drawn as a key).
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

extension ToolbarContent {
    /// No glass behind these items: they draw as ledger keys (`EddyBarKeyStyle`).
    func eddyBarKeys() -> some ToolbarContent {
        sharedBackgroundVisibility(.hidden)
    }
}

extension View {
    /// A top-bar button as a ledger key (secondary by default; `.primary` for Save, Done and the like).
    func eddyBarKey(_ kind: EddyButtonKind = .secondary) -> some View {
        buttonStyle(EddyBarKeyStyle(kind: kind))
    }
}

// MARK: - Empty state

/// "No GTG programs" and the like: a quiet headline, a line of `ink2`, an optional symbol and an optional action key
/// under them. A whole screen's empty state goes in an `.overlay` on the screen (centred, whatever the List draws);
/// an empty card or card group shows an `EddyEmptyRow` instead.
struct EddyEmptyState: View {
    /// The key under the message ("Add a skill goal").
    struct Action {
        let title: String
        var kind: EddyButtonKind = .primary
        let perform: () -> Void

        init(_ title: String, kind: EddyButtonKind = .primary, perform: @escaping () -> Void) {
            self.title = title
            self.kind = kind
            self.perform = perform
        }
    }

    let title: String
    var systemImage: String?
    var message: String?
    var action: Action?

    var body: some View {
        VStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).font(.eddyIcon(size: 28, weight: .light)).foregroundStyle(.ink2)
            }
            Text(title).eddyText(.headline).foregroundStyle(.ink).multilineTextAlignment(.center)
            if let message {
                Text(message).eddyText(.body).foregroundStyle(.ink2).multilineTextAlignment(.center)
            }
            if let action {
                EddyButton(action.title, kind: action.kind, fullWidth: false, action: action.perform)
                    .padding(.top, 4)
            }
        }
        .padding(EddyLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Previews

private struct EddyComponentsPreview: View {
    @State private var done = false
    @State private var chip = "Recovery"

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                EddySection("Checkboxes") {
                    HStack(spacing: 16) {
                        EddyCheckbox(isOn: false, label: "Set 1") {}
                        EddyCheckbox(isOn: done, label: "Set 2") { done.toggle() }
                        EddyCheckbox(isOn: true, label: "Set 3") {}
                        EddyCheckbox(isOn: false, variant: .large, caption: "+4", label: "Log 4 pull-ups") {}
                    }
                }
                EddySection("Today's plan", content: {
                    EddyWarning("Chest is 72% recovered")
                    HStack(spacing: 6) {
                        EddyButton("Start") {}
                        EddyButton("Skip", kind: .secondary) {}
                    }
                }, trailing: { HStack { EddyStatusTag(text: "Planned"); EddyStatusTag(text: "Done", tone: .done) } })
                EddySection("Gauges") {
                    EddyGauge(percent: 52)
                    EddyGauge(percent: 52, fill: EddyPalette.book.recoveryColor(for: 52), showsTarget: true)
                }
                EddySection("Summary") {
                    EddySummaryGrid(items: [
                        EddySummaryItem(key: "Ready", value: "08/22", square: EddyPalette.book.recoveryHigh),
                        EddySummaryItem(key: "Lowest", value: "Quads 52%", square: EddyPalette.book.recoveryLow),
                        EddySummaryItem(key: "Protein", value: "78/131", unit: "g"),
                        EddySummaryItem(key: "This week", value: "3", unit: "workouts"),
                    ])
                }
                EddySection("Chips") {
                    EddyChips(options: ["Recovery", "Measurements", "Photos"], selection: $chip) { $0 }
                }
            }
        }
        .eddyScreen()
    }
}

#Preview("Components · Book") {
    EddyComponentsPreview().environment(\.eddyPalette, .book)
}

#Preview("Components · Light") {
    EddyComponentsPreview().environment(\.eddyPalette, .light)
}

#Preview("Components · Dark") {
    EddyComponentsPreview().environment(\.eddyPalette, .dark).preferredColorScheme(.dark)
}

// MARK: - Charts

extension View {
    /// Chart axes in Grey Ledger: hairline grid, `caption` labels in `ink2`. Marks set their own ink.
    func eddyChartAxes(_ palette: EddyPalette) -> some View {
        chartXAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(palette.hairline)
                AxisTick().foregroundStyle(palette.hairline)
                AxisValueLabel().font(.eddy(.caption)).foregroundStyle(palette.ink2)
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(palette.hairline)
                AxisValueLabel().font(.eddy(.caption)).foregroundStyle(palette.ink2)
            }
        }
    }
}

// MARK: - Swipe and menu actions

extension EddyPalette {
    /// Swipe-action buttons draw a white label on their tint: ink on Book and Light; on Dark the ink is near-white, so
    /// `muted` keeps the label readable. No system red (Grey Ledger: colour only for intensity and the checkbox).
    var swipeTint: Color { theme == .dark ? muted : ink }
}

/// A swipe action's button in the palette's `swipeTint` instead of the system red or grey.
struct EddySwipeTint: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content.tint(palette.swipeTint)
    }
}

/// A menu or context-menu item in plain ink (a resolved `Color`: UIKit-drawn menus don't resolve custom shape
/// styles). iOS may still draw destructive items red; that is system UI, like alerts.
struct EddyMenuTint: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content.tint(palette.ink)
    }
}

extension View {
    /// Tints a swipe action's button ink (see `EddyPalette.swipeTint`).
    func eddySwipeTint() -> some View {
        modifier(EddySwipeTint())
    }

    /// Tints a menu or context-menu item ink.
    func eddyMenuTint() -> some View {
        modifier(EddyMenuTint())
    }
}
