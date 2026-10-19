import SwiftUI
import UIKit

/// The app's root theming (spec §2): resolves Settings → Appearance (`eddy.appearance`, Book by default) to a palette,
/// injects it as `\.eddyPalette`, forces the colour scheme (Book and Light are light, Dark is dark, System follows iOS),
/// tints everything ink, sets JetBrains Mono as the default font, restyles the UIKit bars and shares the choice with
/// the widget extension through the App Group when the build has one.
struct EddyThemeRoot: ViewModifier {
    /// The shared choice changed: running Live Activities redraw in the new paper.
    var onShare: @MainActor () -> Void = {}
    @AppStorage(EddyAppearance.storageKey) private var appearance: EddyAppearance = EddyAppearance.defaultValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let palette = appearance.palette(systemScheme: colorScheme, increasedContrast: contrast == .increased)
        content
            .environment(\.eddyPalette, palette)
            .tint(palette.ink)
            .foregroundStyle(palette.ink)
            .font(.eddy(.body))
            .labeledContentStyle(EddyLabeledContentStyle())
            .preferredColorScheme(appearance.preferredColorScheme)
            // The bars' fonts scale with the text size too, so a Dynamic Type change restyles them as well.
            .onChange(of: EddyUIKitAppearance.Key(palette: palette, typeSize: typeSize), initial: true) { _, new in
                EddyUIKitAppearance.apply(new.palette, typeSize: new.typeSize)
            }
            .onChange(of: appearance, initial: true) { old, new in
                // preferredColorScheme alone may leave a forced Book or Dark on the window when going back to System.
                EddyUIKitAppearance.applyInterfaceStyle(new)
                let changed = Self.share(new, to: EddySharedAppearance.groupDefaults(), uiTesting: AppConfig.isUITesting)
                // A Live Activity reads the paper only when it is drawn: update the running ones so they redraw.
                if changed && old != new { onShare() }
            }
    }

    /// Shares the choice with the widget extension through the App Group; true when that changed it. UI tests share
    /// nothing: their throwaway themes (`-eddy-appearance`) must not reach the real App Group.
    @discardableResult
    static func share(_ appearance: EddyAppearance, to defaults: UserDefaults?, uiTesting: Bool) -> Bool {
        guard !uiTesting else { return false }
        return EddySharedAppearance.publish(appearance, to: defaults)
    }
}

extension View {
    /// Applies Settings → Appearance to this hierarchy (the app's root only). `onShare` runs when a new choice has
    /// been shared with the widget extension.
    func eddyThemeRoot(onShare: @escaping @MainActor () -> Void = {}) -> some View {
        modifier(EddyThemeRoot(onShare: onShare))
    }

    /// A screen's paper: hides List and Form backgrounds and fills the screen, safe areas included.
    func eddyScreen() -> some View {
        modifier(EddyScreenModifier())
    }

    /// A plain List in Grey Ledger: each section a card group inset from the screen edges (Ledger depth).
    func eddyList() -> some View {
        listStyle(.plain).eddyScreen().eddyCardColumn()
            // Card groups close with thin rows (`EddyListSection`); their content rows keep the system's height
            // (`EddyListMetrics.rowMinHeight`).
            .environment(\.defaultMinListRowHeight, 0)
            // Room under the last card for its print and shadow, as between cards.
            .safeAreaPadding(.bottom, EddyLayout.cardGap)
    }

    /// A settings-style List (what was a Form): each section a card group inset from the screen edges. Drawn plain:
    /// iOS 26 rounds grouped sections (and every Form) with a large radius the ledger doesn't use, so screens use a
    /// List rather than a Form.
    func eddyForm() -> some View {
        eddyList()
    }

    /// List rows as the middle of a card group: the card fill between its side edges, `cardPad` insets and row
    /// hairlines between rows. `EddyListSection` applies it and closes the card above the first row and under the
    /// last; use that for a whole card.
    func eddyRows() -> some View {
        modifier(EddyRowsModifier())
    }

    /// Narrows a List's rows to the card column (`cardMargin` from the screen edges), paper either side.
    func eddyCardColumn() -> some View {
        modifier(EddyCardColumnModifier())
    }
}

struct EddyScreenModifier: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(palette.paper)
    }
}

struct EddyCardColumnModifier: ViewModifier {
    // Content margins, not padding: a padded List no longer spans the screen, so the navigation bar stops following
    // it and its large title scrolled away instead of collapsing into the bar. The cards' edges are the rows' own
    // backgrounds (`EddyCardPiece`) and the hairlines between rows follow the row content (`eddyRows`), so both stay
    // within the column.
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, EddyLayout.cardMargin, for: .scrollContent)
            .background(palette.paper)
    }
}

struct EddyRowsModifier: ViewModifier {
    @Environment(\.eddyPalette) private var palette
    @Environment(\.eddyOnTray) private var onTray

    func body(content: Content) -> some View {
        content
            // Each row is a middle piece of the card (on its tray, if any); `EddyListSection`'s first and last rows
            // close it.
            .listRowBackground(EddyCardRowFill(onTray: onTray))
            // Content `cardPad` inside the card's edges, as on `EddyCard`; the system's vertical insets.
            .listRowInsets(EdgeInsets(top: EddyListMetrics.rowInset, leading: EddyLayout.cardPad,
                                      bottom: EddyListMetrics.rowInset, trailing: EddyLayout.cardPad))
            // The `hairline` between rows (as `EddyRowStack` draws `EddyRule(.hairline)` in cards), inside the card's
            // padding on both sides; none above the first row or under the last (the card's own edges close it).
            .listRowSeparatorTint(palette.hairline)
            .listSectionSeparator(.hidden)
            // The guides read the row's width, not its content's: a row narrower than the card (a short caption, a
            // label that hugs its text) drew a hairline only as long as its text. A List places a row's content at
            // its leading edge, so the frame moves nothing.
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
    }
}

/// List row sizes in card groups. The List's own minimum row height is 0 (`eddyList`) so the card's closing rows can be
/// thin; content rows get iOS 26's row height and insets back explicitly.
enum EddyListMetrics {
    /// iOS 26's minimum List row height.
    static let rowMinHeight: CGFloat = 52
    /// iOS 26's vertical List row inset.
    static let rowInset: CGFloat = 15
    /// The least a content row's own content is, inside its insets.
    static let rowContentMinHeight = rowMinHeight - 2 * rowInset
}

/// A card group row's background: a middle piece of the card (`EddyCardPiece`: the card fill, or `fill`, between the
/// card's 1 pt side edges), on its tray when the card group sits on one (`onTray`). The tray is passed in, not read
/// here: a List row background doesn't see the environment its row was given.
struct EddyCardRowFill: View {
    var fill: Color?
    var onTray: EddyTrayPlace?

    var body: some View {
        EddyCardPiece(position: .middle, tray: onTray?.trayPiece(closingRow: false), face: fill)
    }
}

/// `LabeledContent`: the label in ink, the value in `ink2` (system grey would be off-palette). iOS lays Toggle, Stepper,
/// Picker and DatePicker rows out through this style too, so the value is centred on the row: on the first text
/// baseline, a switch or a stepper (which have no baseline) sat with its bottom on the label's baseline, below the label.
struct EddyLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            configuration.content
                .foregroundStyle(.ink2)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// UIKit pieces SwiftUI draws through UIKit: navigation bar titles and backgrounds, bar buttons and segmented controls.
/// Re-applied whenever the palette or the Dynamic Type size changes, to the appearance proxies (new bars) and to the
/// bars already on screen. Their fonts scale with the text size up to a cap, so the bars never crowd out the screen.
@MainActor
enum EddyUIKitAppearance {
    /// What the bars are styled for.
    struct Key: Equatable {
        var palette: EddyPalette
        var typeSize: DynamicTypeSize
    }

    /// The largest point sizes the bars' fonts grow to.
    enum Cap {
        /// The inline navigation title.
        static let title: CGFloat = 22
        /// The large navigation title (`display`, 34 pt by default).
        static let largeTitle: CGFloat = 40
        /// Bar button titles.
        static let button: CGFloat = 22
        /// Segmented control labels.
        static let segment: CGFloat = 17
        /// The navigation subtitle (Today's date), a `label`.
        static let subtitle: CGFloat = 15
    }

    private(set) static var current: Key?

    static func apply(_ palette: EddyPalette, typeSize: DynamicTypeSize) {
        let key = Key(palette: palette, typeSize: typeSize)
        guard key != current else { return }
        current = key
        let nav = UINavigationBar.appearance()
        nav.standardAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: false)
        nav.compactAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: false)
        nav.scrollEdgeAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: true)
        nav.compactScrollEdgeAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: true)
        nav.tintColor = palette.tokens.ink.uiColor
        let toolbar = UIToolbar.appearance()
        toolbar.standardAppearance = toolbarAppearance(palette, typeSize: typeSize)
        toolbar.compactAppearance = toolbarAppearance(palette, typeSize: typeSize)
        toolbar.scrollEdgeAppearance = toolbarAppearance(palette, typeSize: typeSize)
        toolbar.compactScrollEdgeAppearance = toolbarAppearance(palette, typeSize: typeSize)
        toolbar.tintColor = palette.tokens.ink.uiColor
        configure(UISegmentedControl.appearance(), palette, typeSize: typeSize)
        UIRefreshControl.appearance().tintColor = palette.resolved(.ink2).uiColor
        UIPageControl.appearance().currentPageIndicatorTintColor = palette.tokens.ink.uiColor
        UIPageControl.appearance().pageIndicatorTintColor = palette.tokens.muted.uiColor
        refreshVisibleViews(palette, typeSize: typeSize)
    }

    /// Sets every window's interface style to the choice (System clears the override), alongside SwiftUI's
    /// `preferredColorScheme`.
    static func applyInterfaceStyle(_ appearance: EddyAppearance, to windows: [UIWindow]? = nil) {
        let all = windows ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in all where window.overrideUserInterfaceStyle != appearance.interfaceStyle {
            window.overrideUserInterfaceStyle = appearance.interfaceStyle
        }
    }

    private static func font(_ style: EddyTextStyle, weight: EddyWeight? = nil, cap: CGFloat,
                             _ typeSize: DynamicTypeSize) -> UIFont {
        UIFont.eddy(style, weight: weight, maximumPointSize: cap, typeSize: typeSize)
    }

    /// Clear at the scroll edge, where the large title shows (iOS 26 draws it under the bar's background, so an opaque
    /// edge hid it); opaque paper with a hairline once content scrolls under the bar.
    static func navigationAppearance(_ palette: EddyPalette, typeSize: DynamicTypeSize,
                                     atScrollEdge: Bool) -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        if atScrollEdge {
            appearance.configureWithTransparentBackground()
        } else {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = palette.tokens.paper.uiColor
            appearance.shadowColor = palette.resolved(.hairline).uiColor
        }
        let ink = palette.tokens.ink.uiColor
        appearance.titleTextAttributes = [
            .foregroundColor: ink,
            .font: font(.headline, cap: Cap.title, typeSize),
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: ink,
            .font: font(.display, cap: Cap.largeTitle, typeSize),
            .kern: EddyTextStyle.display.tracking,
        ]
        // Today's date under its title, in `label` as the section headers are (the string is uppercased by the caller:
        // a bar has no `textCase`).
        let subtitle: [NSAttributedString.Key: Any] = [
            .foregroundColor: palette.resolved(.ink2).uiColor,
            .font: font(.label, cap: Cap.subtitle, typeSize),
            .kern: EddyTextStyle.label.tracking,
        ]
        appearance.subtitleTextAttributes = subtitle
        appearance.largeSubtitleTextAttributes = subtitle
        let body = font(.body, cap: Cap.button, typeSize)
        let bold = font(.body, weight: .bold, cap: Cap.button, typeSize)
        let button = UIBarButtonItemAppearance(style: .plain)
        button.normal.titleTextAttributes = [.foregroundColor: ink, .font: body]
        button.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor, .font: body]
        appearance.buttonAppearance = button
        appearance.backButtonAppearance = button
        let done = UIBarButtonItemAppearance(style: .done)
        done.normal.titleTextAttributes = [.foregroundColor: ink, .font: bold]
        done.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor, .font: bold]
        appearance.doneButtonAppearance = done
        return appearance
    }

    /// Bottom bars (e.g. Photos → Compare) sit on paper behind a hairline, like the navigation bar.
    static func toolbarAppearance(_ palette: EddyPalette, typeSize: DynamicTypeSize) -> UIToolbarAppearance {
        let appearance = UIToolbarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = palette.tokens.paper.uiColor
        appearance.shadowColor = palette.resolved(.hairline).uiColor
        let body = font(.body, cap: Cap.button, typeSize)
        let button = UIBarButtonItemAppearance(style: .plain)
        button.normal.titleTextAttributes = [.foregroundColor: palette.tokens.ink.uiColor, .font: body]
        button.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor, .font: body]
        appearance.buttonAppearance = button
        return appearance
    }

    static func configure(_ control: UISegmentedControl, _ palette: EddyPalette, typeSize: DynamicTypeSize) {
        let label = font(.label, cap: Cap.segment, typeSize)
        control.selectedSegmentTintColor = palette.tokens.ink.uiColor
        control.backgroundColor = palette.tokens.paper.uiColor
        control.setTitleTextAttributes([.foregroundColor: palette.tokens.paper.uiColor, .font: label], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: palette.resolved(.ink2).uiColor, .font: label], for: .normal)
    }

    /// Appearance proxies only reach views created afterwards: restyle the bars already on screen too.
    private static func refreshVisibleViews(_ palette: EddyPalette, typeSize: DynamicTypeSize) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) {
            visit(window, palette, typeSize)
        }
    }

    private static func visit(_ view: UIView, _ palette: EddyPalette, _ typeSize: DynamicTypeSize) {
        if let bar = view as? UINavigationBar {
            bar.standardAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: false)
            bar.compactAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: false)
            bar.scrollEdgeAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: true)
            bar.compactScrollEdgeAppearance = navigationAppearance(palette, typeSize: typeSize, atScrollEdge: true)
            bar.tintColor = palette.tokens.ink.uiColor
        } else if let toolbar = view as? UIToolbar {
            toolbar.standardAppearance = toolbarAppearance(palette, typeSize: typeSize)
            toolbar.compactAppearance = toolbarAppearance(palette, typeSize: typeSize)
            toolbar.scrollEdgeAppearance = toolbarAppearance(palette, typeSize: typeSize)
            toolbar.compactScrollEdgeAppearance = toolbarAppearance(palette, typeSize: typeSize)
            toolbar.tintColor = palette.tokens.ink.uiColor
        } else if let control = view as? UISegmentedControl {
            configure(control, palette, typeSize: typeSize)
        }
        for subview in view.subviews {
            visit(subview, palette, typeSize)
        }
    }
}

extension EddyAppearance {
    /// The UIKit counterpart of `preferredColorScheme`: Book and Light are light, Dark is dark, System sets nothing.
    var interfaceStyle: UIUserInterfaceStyle {
        switch preferredColorScheme {
        case .light?: .light
        case .dark?: .dark
        default: .unspecified
        }
    }
}
