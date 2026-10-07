import SwiftUI
import UIKit

/// The app's root theming (spec §2): resolves Settings → Appearance (`eddy.appearance`, Book by default) to a palette,
/// injects it as `\.eddyPalette`, forces the colour scheme (Book and Light are light, Dark is dark, System follows iOS),
/// tints everything ink, sets JetBrains Mono as the default font, restyles the UIKit bars and shares the choice with
/// the widget extension through the App Group when the build has one.
struct EddyThemeRoot: ViewModifier {
    @AppStorage(EddyAppearance.storageKey) private var appearance: EddyAppearance = EddyAppearance.defaultValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let palette = appearance.palette(systemScheme: colorScheme, increasedContrast: contrast == .increased)
        content
            .environment(\.eddyPalette, palette)
            .tint(palette.ink)
            .foregroundStyle(palette.ink)
            .font(.eddy(.body))
            .labeledContentStyle(EddyLabeledContentStyle())
            .preferredColorScheme(appearance.preferredColorScheme)
            .onChange(of: palette, initial: true) { _, new in
                EddyUIKitAppearance.apply(new)
            }
            .onChange(of: appearance, initial: true) { _, new in
                EddySharedAppearance.publish(new, to: EddySharedAppearance.groupDefaults())
            }
    }
}

extension View {
    /// Applies Settings → Appearance to this hierarchy (the app's root only).
    func eddyThemeRoot() -> some View {
        modifier(EddyThemeRoot())
    }

    /// A screen's paper: hides List and Form backgrounds and fills the screen, safe areas included.
    func eddyScreen() -> some View {
        modifier(EddyScreenModifier())
    }

    /// A plain List in Grey Ledger: no cards, hairline rows on paper (spec §7.5).
    func eddyList() -> some View {
        listStyle(.plain).eddyScreen()
    }

    /// A Form or grouped List that keeps its grouped structure but draws no cards: rows sit on the paper.
    func eddyForm() -> some View {
        eddyScreen()
    }

    /// List rows on paper with hairline separators. Apply to a `Section` or `ForEach` inside a List or Form.
    func eddyRows() -> some View {
        modifier(EddyRowsModifier())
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

struct EddyRowsModifier: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content
            .listRowBackground(palette.paper)
            .listRowSeparatorTint(palette.hairline)
            .listSectionSeparatorTint(palette.hairline)
    }
}

/// `LabeledContent`: the label in ink, the value in `ink2` (system grey would be off-palette).
struct EddyLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            configuration.content
                .foregroundStyle(.ink2)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// UIKit pieces SwiftUI draws through UIKit: navigation bar titles and backgrounds, bar buttons and segmented controls.
/// Re-applied whenever the palette changes, to the appearance proxies (new bars) and to the bars already on screen.
@MainActor
enum EddyUIKitAppearance {
    private(set) static var current: EddyPalette?

    static func apply(_ palette: EddyPalette) {
        guard palette != current else { return }
        current = palette
        let nav = UINavigationBar.appearance()
        nav.standardAppearance = navigationAppearance(palette, transparent: false)
        nav.compactAppearance = navigationAppearance(palette, transparent: false)
        nav.scrollEdgeAppearance = navigationAppearance(palette, transparent: true)
        nav.compactScrollEdgeAppearance = navigationAppearance(palette, transparent: true)
        nav.tintColor = palette.tokens.ink.uiColor
        let toolbar = UIToolbar.appearance()
        toolbar.standardAppearance = toolbarAppearance(palette)
        toolbar.compactAppearance = toolbarAppearance(palette)
        toolbar.scrollEdgeAppearance = toolbarAppearance(palette)
        toolbar.compactScrollEdgeAppearance = toolbarAppearance(palette)
        toolbar.tintColor = palette.tokens.ink.uiColor
        configure(UISegmentedControl.appearance(), palette)
        UIRefreshControl.appearance().tintColor = palette.resolved(.ink2).uiColor
        UIPageControl.appearance().currentPageIndicatorTintColor = palette.tokens.ink.uiColor
        UIPageControl.appearance().pageIndicatorTintColor = palette.tokens.muted.uiColor
        refreshVisibleViews(palette)
    }

    static func navigationAppearance(_ palette: EddyPalette, transparent: Bool) -> UINavigationBarAppearance {
        let appearance = UINavigationBarAppearance()
        if transparent {
            appearance.configureWithTransparentBackground()
        } else {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = palette.tokens.paper.uiColor
            appearance.shadowColor = palette.resolved(.hairline).uiColor
        }
        let ink = palette.tokens.ink.uiColor
        appearance.titleTextAttributes = [
            .foregroundColor: ink,
            .font: UIFont.eddy(.headline),
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: ink,
            .font: UIFont.eddy(.display),
            .kern: EddyTextStyle.display.tracking,
        ]
        let button = UIBarButtonItemAppearance(style: .plain)
        button.normal.titleTextAttributes = [.foregroundColor: ink, .font: UIFont.eddy(.body)]
        button.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor, .font: UIFont.eddy(.body)]
        appearance.buttonAppearance = button
        appearance.backButtonAppearance = button
        let done = UIBarButtonItemAppearance(style: .done)
        done.normal.titleTextAttributes = [.foregroundColor: ink, .font: UIFont.eddy(.body, weight: .bold)]
        done.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor,
                                             .font: UIFont.eddy(.body, weight: .bold)]
        appearance.doneButtonAppearance = done
        return appearance
    }

    /// Bottom bars (e.g. Photos → Compare) sit on paper behind a hairline, like the navigation bar.
    static func toolbarAppearance(_ palette: EddyPalette) -> UIToolbarAppearance {
        let appearance = UIToolbarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = palette.tokens.paper.uiColor
        appearance.shadowColor = palette.resolved(.hairline).uiColor
        let button = UIBarButtonItemAppearance(style: .plain)
        button.normal.titleTextAttributes = [.foregroundColor: palette.tokens.ink.uiColor, .font: UIFont.eddy(.body)]
        button.disabled.titleTextAttributes = [.foregroundColor: palette.tokens.muted.uiColor, .font: UIFont.eddy(.body)]
        appearance.buttonAppearance = button
        return appearance
    }

    static func configure(_ control: UISegmentedControl, _ palette: EddyPalette) {
        control.selectedSegmentTintColor = palette.tokens.ink.uiColor
        control.backgroundColor = palette.tokens.paper.uiColor
        control.setTitleTextAttributes([.foregroundColor: palette.tokens.paper.uiColor,
                                        .font: UIFont.eddy(.label)], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: palette.resolved(.ink2).uiColor,
                                        .font: UIFont.eddy(.label)], for: .normal)
    }

    /// Appearance proxies only reach views created afterwards: restyle the bars already on screen too.
    private static func refreshVisibleViews(_ palette: EddyPalette) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) {
            visit(window, palette)
        }
    }

    private static func visit(_ view: UIView, _ palette: EddyPalette) {
        if let bar = view as? UINavigationBar {
            bar.standardAppearance = navigationAppearance(palette, transparent: false)
            bar.compactAppearance = navigationAppearance(palette, transparent: false)
            bar.scrollEdgeAppearance = navigationAppearance(palette, transparent: true)
            bar.compactScrollEdgeAppearance = navigationAppearance(palette, transparent: true)
            bar.tintColor = palette.tokens.ink.uiColor
        } else if let toolbar = view as? UIToolbar {
            toolbar.standardAppearance = toolbarAppearance(palette)
            toolbar.compactAppearance = toolbarAppearance(palette)
            toolbar.scrollEdgeAppearance = toolbarAppearance(palette)
            toolbar.compactScrollEdgeAppearance = toolbarAppearance(palette)
            toolbar.tintColor = palette.tokens.ink.uiColor
        } else if let control = view as? UISegmentedControl {
            configure(control, palette)
        }
        for subview in view.subviews {
            visit(subview, palette)
        }
    }
}
