import SwiftUI

// Rows (spec §6, §7.7): one row anatomy, one separator and one chevron for every list, whether the rows sit in a List
// card group (`EddyListSection`) or in a card on a scrolling screen (`EddyRowStack`).

// MARK: - Separator

extension EddyPalette {
    /// The hairline between two rows, in List card groups (`eddyRows`) and card row stacks (`EddyRowStack`) alike.
    var rowSeparator: Color { hairline }
}

/// The line between two rows of a card on a scrolling screen: the same hairline (`EddyPalette.rowSeparator`, one device
/// pixel) that a List card group draws between its rows, across the card's content width as the List's runs between
/// its `cardPad` insets.
struct EddyRowSeparator: View {
    var body: some View {
        EddyRule(.hairline)
    }
}

// MARK: - Row stack

/// Rows in a card on a scrolling screen (Today's cards, Recovery's list): each row `rowPad` above and below, with the
/// row separator between rows and none above the first or under the last (the card's edges close it), like a List card
/// group. Each subview of `content` is a row: a `ForEach`'s elements, or static rows one after another; a row that
/// draws as more than one view goes in a stack of its own.
struct EddyRowStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id { EddyRowSeparator() }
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

// MARK: - Row

/// How much a row's title stands out.
enum EddyRowProminence: Sendable {
    /// A thing in a list (a workout, routine, program, key, food): the title in `headline`.
    case primary
    /// A choice or a setting (an appearance, a time zone, a skill to add): the title in `body`, as Settings' rows.
    case secondary
}

/// A list row (spec §7.7): an optional leading view (an icon, an index, a thumbnail), the title over an optional
/// `caption` subtitle in `ink2` and any further detail lines, then an optional trailing view (a value, a tag, a switch,
/// a chevron) centred on the row. The title takes the surrounding foreground (ink; `ink2` for a quiet row). The row draws
/// no vertical padding of its own: its container gives it (a List row's insets, `EddyRowStack`'s `rowPad`). Plain `Text`
/// in `details` takes the subtitle's style. A lone trailing closure is the trailing view; details come with a trailing
/// view (`trailing: { EmptyView() }` for none) and a leading view with both, so no two initialisers match one call.
struct EddyRow<Leading: View, Details: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var prominence: EddyRowProminence = .primary
    /// The subtitle's line limit (nil: as many as it needs).
    var subtitleLines: Int?
    let leading: Leading
    let details: Details
    let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, prominence: EddyRowProminence = .primary, subtitleLines: Int? = nil,
         @ViewBuilder leading: () -> Leading, @ViewBuilder details: () -> Details,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.prominence = prominence
        self.subtitleLines = subtitleLines
        self.leading = leading()
        self.details = details()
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
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                        .multilineTextAlignment(.leading)
                }
                details
                    .eddyText(.caption)
                    .foregroundStyle(.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .contentShape(Rectangle())
    }
}

extension EddyRow where Leading == EmptyView {
    init(_ title: String, subtitle: String? = nil, prominence: EddyRowProminence = .primary, subtitleLines: Int? = nil,
         @ViewBuilder details: () -> Details, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, subtitle: subtitle, prominence: prominence, subtitleLines: subtitleLines,
                  leading: { EmptyView() }, details: details, trailing: trailing)
    }
}

extension EddyRow where Leading == EmptyView, Details == EmptyView {
    init(_ title: String, subtitle: String? = nil, prominence: EddyRowProminence = .primary, subtitleLines: Int? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title, subtitle: subtitle, prominence: prominence, subtitleLines: subtitleLines,
                  leading: { EmptyView() }, details: { EmptyView() }, trailing: trailing)
    }
}

extension EddyRow where Leading == EmptyView, Details == EmptyView, Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, prominence: EddyRowProminence = .primary, subtitleLines: Int? = nil) {
        self.init(title, subtitle: subtitle, prominence: prominence, subtitleLines: subtitleLines,
                  leading: { EmptyView() }, details: { EmptyView() }, trailing: { EmptyView() })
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
    /// Opens something (`EddyChevron`).
    case chevron
    /// Adds or starts something: a `+` in `ink2`.
    case add
}

/// A link row's face: an `EddyRow` (title in `body`) ending in the chevron or `+`, 44 pt tall at least with its row's
/// padding, the whole row tappable. `EddyLinkRow` puts it in a NavigationLink or a Button; other wrappers (`AgentSetupLink`) use it as their
/// label with `.buttonStyle(.plain)`.
struct EddyLinkLabel: View {
    let title: String
    var subtitle: String?
    var glyph: EddyLinkGlyph = .chevron
    /// The title in `ink2` (a quiet prompt such as "No plan yet. Ask your agent").
    var isQuiet = false

    init(_ title: String, subtitle: String? = nil, glyph: EddyLinkGlyph = .chevron, isQuiet: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.glyph = glyph
        self.isQuiet = isQuiet
    }

    var body: some View {
        EddyRow(title, subtitle: subtitle, prominence: .secondary) {
            switch glyph {
            case .chevron: EddyChevron()
            case .add: Text("+").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
            }
        }
        .foregroundStyle(isQuiet ? EddyToken.ink2 : EddyToken.ink)
        // 44 pt with the row's padding (`EddyRowStack`, or a List row's larger insets) …
        .frame(minHeight: EddyLayout.minTap - 2 * EddyLayout.rowPad)
        // … and the padding takes the tap too.
        .padding(.vertical, EddyLayout.rowPad)
        .contentShape(Rectangle())
        .padding(.vertical, -EddyLayout.rowPad)
    }
}

/// A row that opens a screen (NavigationLink) or runs an action (Button), drawn as `EddyLinkLabel`. For cards on a
/// scrolling screen; a List draws its NavigationLink rows' chevrons itself.
struct EddyLinkRow<Destination: View>: View {
    let label: EddyLinkLabel
    let destination: Destination?
    let action: (() -> Void)?

    /// Opens `destination`.
    init(_ title: String, subtitle: String? = nil, glyph: EddyLinkGlyph = .chevron, isQuiet: Bool = false,
         @ViewBuilder destination: () -> Destination) {
        label = EddyLinkLabel(title, subtitle: subtitle, glyph: glyph, isQuiet: isQuiet)
        self.destination = destination()
        action = nil
    }

    var body: some View {
        if let destination {
            NavigationLink { destination } label: { label }
                .buttonStyle(.plain)
        } else if let action {
            Button(action: action) { label }
                .buttonStyle(.plain)
        }
    }
}

extension EddyLinkRow where Destination == Never {
    /// Runs `action`.
    init(_ title: String, subtitle: String? = nil, glyph: EddyLinkGlyph = .chevron, isQuiet: Bool = false,
         action: @escaping () -> Void) {
        label = EddyLinkLabel(title, subtitle: subtitle, glyph: glyph, isQuiet: isQuiet)
        destination = nil
        self.action = action
    }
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
            .frame(minHeight: EddyLayout.minTap)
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
