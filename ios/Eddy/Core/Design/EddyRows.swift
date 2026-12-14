import SwiftUI

// Rows (spec §6, §7.7): one row anatomy, one separator, one tap area and one link face for every list, whether the
// rows sit in a List card group (`EddyListSection`) or in a card on a scrolling screen (`EddyRowStack`).

// MARK: - Row stack

/// Rows in a card on a scrolling screen (Today's cards, Recovery's list): each row `rowPad` above and below, with the
/// row hairline (`EddyRule(.hairline)`, the line a List card group draws between its rows) between rows and none above
/// the first or under the last (the card's edges close it). Each subview of `content` is a row: a `ForEach`'s
/// elements, or static rows one after another; a row that draws as more than one view goes in a stack of its own. A
/// tappable row takes its taps over that padding too (`eddyRowTapArea()`).
struct EddyRowStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { EddyRule(.hairline) }
                    row
                        .padding(.vertical, EddyLayout.rowPad)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

extension EddyRowStack {
    /// One row per element of `data`.
    init<Data: RandomAccessCollection, ID: Hashable, Row: View>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder row: @escaping (Data.Element) -> Row
    ) where Content == ForEach<Data, ID, Row> {
        self.init { ForEach(data, id: id, content: row) }
    }

    /// One row per identifiable element of `data`.
    init<Data: RandomAccessCollection, Row: View>(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row)
    where Data.Element: Identifiable, Content == ForEach<Data, Data.Element.ID, Row> {
        self.init { ForEach(data, content: row) }
    }
}

// MARK: - Tap area and detail lines

extension View {
    /// A tappable row's hit area, on the label of a plain Button or NavigationLink row: the whole width, at least
    /// `minTap` tall counting the `rowPad` its container puts above and below it (`EddyRowStack`; a List row's insets
    /// are larger), and that padding takes the tap too. The container pads outside the button, so without this a plain
    /// button answered only where its label drew. The one place a row's 44 pt minimum lives.
    func eddyRowTapArea() -> some View {
        frame(maxWidth: .infinity, minHeight: EddyLayout.minTap - 2 * EddyLayout.rowPad, alignment: .leading)
            .padding(.vertical, EddyLayout.rowPad)
            .contentShape(Rectangle())
            .padding(.vertical, -EddyLayout.rowPad)
    }

    /// A row's detail line that is more than text (a gauge, a menu, a link), in the detail lines' style (`caption`,
    /// `ink2`), stacked under a bare `EddyRow`.
    func eddyRowDetail() -> some View {
        eddyText(.caption).foregroundStyle(.ink2)
    }
}

// MARK: - Row

/// How much a row's title stands out.
enum EddyRowProminence: Sendable {
    /// A thing in a list (a workout, routine, program, key, food): the title in `headline`.
    case primary
    /// A choice or a setting (an appearance, a time zone, a skill to add): the title in `body`, as Settings' rows.
    case secondary
}

/// A list row (spec §7.7): an optional `leading` view (an icon, an index, a thumbnail), the title over an optional
/// `subtitle` and any further `details` lines (`caption` in `ink2`), then an optional trailing view (a value, a tag, a
/// switch) centred on the row. The title is ink (`ink2` when `isQuiet`) whatever a button or link around it would tint
/// it. The row draws no vertical padding of its own: its container gives it (a List row's insets, `EddyRowStack`'s
/// `rowPad`). `leading` is a value and `trailing` the only closure, so a lone trailing closure means one thing.
struct EddyRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var details: [String] = []
    var prominence: EddyRowProminence = .primary
    /// The subtitle's line limit (nil: as many as it needs).
    var subtitleLines: Int?
    /// The title in `ink2`: a quiet prompt such as "No plan yet. Ask your agent".
    var isQuiet = false
    let leading: Leading
    let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, details: [String] = [], prominence: EddyRowProminence = .primary,
         subtitleLines: Int? = nil, isQuiet: Bool = false, leading: Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.details = details
        self.prominence = prominence
        self.subtitleLines = subtitleLines
        self.isQuiet = isQuiet
        self.leading = leading
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .eddyText(prominence == .primary ? .headline : .body)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle)
                        .lineLimit(subtitleLines)
                        .eddyRowDetail()
                        .multilineTextAlignment(.leading)
                }
                ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .eddyRowDetail()
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .foregroundStyle(isQuiet ? EddyToken.ink2 : EddyToken.ink)
        .contentShape(Rectangle())
    }
}

extension EddyRow where Leading == EmptyView {
    init(_ title: String, subtitle: String? = nil, details: [String] = [], prominence: EddyRowProminence = .primary,
         subtitleLines: Int? = nil, isQuiet: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, subtitle: subtitle, details: details, prominence: prominence, subtitleLines: subtitleLines,
                  isQuiet: isQuiet, leading: EmptyView(), trailing: trailing)
    }
}

extension EddyRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, details: [String] = [], prominence: EddyRowProminence = .primary,
         subtitleLines: Int? = nil, isQuiet: Bool = false, leading: Leading) {
        self.init(title, subtitle: subtitle, details: details, prominence: prominence, subtitleLines: subtitleLines,
                  isQuiet: isQuiet, leading: leading, trailing: { EmptyView() })
    }
}

extension EddyRow where Leading == EmptyView, Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, details: [String] = [], prominence: EddyRowProminence = .primary,
         subtitleLines: Int? = nil, isQuiet: Bool = false) {
        self.init(title, subtitle: subtitle, details: details, prominence: prominence, subtitleLines: subtitleLines,
                  isQuiet: isQuiet, leading: EmptyView(), trailing: { EmptyView() })
    }
}

// MARK: - Chevron and link rows

/// The disclosure chevron Eddy draws itself, sized and coloured like the one a List draws on its NavigationLink rows, so
/// a link looks the same in a List and in a card. `isExpanded` turns it down (a row that shows or hides its content).
struct EddyChevron: View {
    var isExpanded = false
    @ScaledMetric private var size: CGFloat
    @Environment(\.eddyPalette) private var palette

    /// `size`: the glyph's point size at the default text size (a List's, 12 pt; smaller beside a tile's `micro` key).
    init(isExpanded: Bool = false, size: CGFloat = 12) {
        self.isExpanded = isExpanded
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.eddyIcon(size: size, weight: .semibold))
            .foregroundStyle(palette.muted)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .accessibilityHidden(true)
    }
}

/// What a link row ends with.
enum EddyLinkGlyph: Sendable {
    /// Opens something, or shows and hides it (`EddyChevron`).
    case chevron
    /// Adds or starts something: a `+` in `ink2`.
    case add
}

/// A link row (`.buttonStyle(.eddyLink())`): the label, then the chevron or `+` centred on the row, over the row's
/// whole tap area (`eddyRowTapArea()`). The one face for a row that opens or runs something, so a NavigationLink, a
/// Button and `AgentSetupLink` draw alike in a card and in a List. A bare title (`NavigationLink("This week") { … }`)
/// reads in `body` ink like a settings row; a label with more to say is an `EddyRow` (a subtitle, `headline`,
/// `isQuiet`). A List draws its own chevron on NavigationLink rows; this is for every other link row.
struct EddyLinkButtonStyle: ButtonStyle {
    var glyph: EddyLinkGlyph = .chevron
    /// The chevron turned down (`EddyChevron(isExpanded:)`): the row is showing its content.
    var isExpanded = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
                .eddyText(.body)
                .foregroundStyle(.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch glyph {
            case .chevron: EddyChevron(isExpanded: isExpanded)
            case .add: Text("+").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
            }
        }
        .eddyRowTapArea()
        // The plain style's press feedback, which a custom style has to draw itself.
        .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == EddyLinkButtonStyle {
    /// A link row: the label, then the chevron (or `+`), the whole row tappable (`EddyLinkButtonStyle`).
    static func eddyLink(_ glyph: EddyLinkGlyph = .chevron, isExpanded: Bool = false) -> EddyLinkButtonStyle {
        EddyLinkButtonStyle(glyph: glyph, isExpanded: isExpanded)
    }
}

/// A plain action row in a List (`Button("Pause until tomorrow")`): the label over the row's whole tap area, dimmed
/// while pressed. The card row backgrounds hide the system's highlight, so a bare Button gave no sign it was touched.
struct EddyActionRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .eddyText(.body)
            .foregroundStyle(.ink)
            .multilineTextAlignment(.leading)
            .eddyRowTapArea()
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.5 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == EddyActionRowButtonStyle {
    /// A plain action row with press feedback (`EddyActionRowButtonStyle`).
    static var eddyActionRow: EddyActionRowButtonStyle { EddyActionRowButtonStyle() }
}

// MARK: - Selection rows

/// A choice in a list of choices (Settings → Appearance, a time zone, an exercise to pick, a superset's partners): an
/// `EddyRow` (title in `body`) with an ink check while selected. VoiceOver reads it as a selected or unselected button.
struct EddySelectRow: View {
    let title: String
    var subtitle: String?
    let isSelected: Bool
    let action: () -> Void

    init(_ title: String, subtitle: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            EddyRow(title, subtitle: subtitle, prominence: .secondary) {
                Image(systemName: "checkmark")
                    .font(.eddy(.body, weight: .bold))
                    .foregroundStyle(.ink)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .eddyRowTapArea()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Empty rows

/// The line a card or List card group shows when it has no rows ("No workouts yet"): `body` in `ink2`, sentence case
/// and no full stop, at least a row's height.
struct EddyEmptyRow: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .eddyText(.body)
            .foregroundStyle(.ink2)
            .frame(maxWidth: .infinity, minHeight: EddyListMetrics.rowContentMinHeight, alignment: .leading)
    }
}
