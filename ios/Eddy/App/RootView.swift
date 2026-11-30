import Combine
import SwiftData
import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HealthDefaults.onboardingDismissed) private var healthOnboardingDismissed = false
    @State private var showHealthOnboarding = false
    @State private var tab: AppTab = .today
    @State private var routedProgram: GTGProgram?
    @State private var showNotificationSettings = false
    /// What changed since the version last opened; shown once after an update.
    @State private var whatsNew: WhatsNewItem?

    var body: some View {
        Group {
            if app.auth.userId == nil || app.isConfirmingAccountDeletion {
                SignInView()
            } else {
                MainTabView(selection: $tab)
                    .notificationPrimer()
                    .task {
                        // M6: ask once on a device with Apple Health (UI tests: only with -eddy-ui-health).
                        showHealthOnboarding = app.health.isAvailable && !app.health.hasRequestedAuthorization
                            && !healthOnboardingDismissed
                    }
                    .eddySheet(isPresented: $showHealthOnboarding) {
                        // The notification explanation waits until Health onboarding is done.
                        HealthOnboardingView().notificationPrimer(presents: false).environment(app)
                    }
                    // Up while a workout runs, unless it was minimised (⌄): then the tabs show its resume bar.
                    .eddyFullScreenCover(isPresented: Binding(get: { app.showsLiveWorkout }, set: { _ in })) {
                        if let session = app.activeSession {
                            LiveWorkoutView(session: session)
                                .environment(app)
                        }
                    }
                    .eddySheet(item: $routedProgram) { program in
                        NavigationStack { GTGProgramDetailView(program: program) }
                            .notificationPrimer()
                    }
                    .task {
                        let releases = WhatsNew.releasesToShow()
                        if !releases.isEmpty { whatsNew = WhatsNewItem(releases: releases) }
                    }
                    .eddySheet(item: $whatsNew) { item in
                        WhatsNewSheet(releases: item.releases)
                    }
                    .eddySheet(isPresented: $showNotificationSettings) {
                        NavigationStack { NotificationSettingsView() }
                            .notificationPrimer()
                    }
                    .onChange(of: app.pendingRoute, initial: true) { _, route in
                        guard let route else { return }
                        app.pendingRoute = nil
                        follow(route)
                    }
            }
        }
        .task(id: app.auth.userId) {
            await app.refresh()
            // M6: new runs and weigh-ins from Apple Health (a no-op until Health is connected).
            if app.auth.userId != nil { await app.health.importAndSync() }
        }
        .onChange(of: scenePhase) { _, phase in
            Breadcrumbs.add(.app, "Scene \(phase)")
            switch phase {
            case .active:
                Task {
                    await app.refresh()
                    // M6: new runs and weigh-ins from Apple Health (a no-op until Health is connected).
                    if app.auth.userId != nil { await app.health.importAndSync() }
                }
            case .background:
                if app.needsBackgroundRefresh { BackgroundRefresh.schedule() }
            default:
                break
            }
        }
    }

    /// A notification tap (spec §10.2). The rest-over alert brings a minimised live workout back.
    private func follow(_ route: AppRoute) {
        Breadcrumbs.add(.notification, "Opened \(route)")
        switch route {
        case .today:
            tab = .today
        case .liveWorkout:
            app.presentWorkout()
        case .gtgProgram(let id):
            tab = .today
            routedProgram = try? GTGProgram.find(id: id, in: app.context)
        case .notificationSettings:
            showNotificationSettings = true
        case .fuel:
            tab = .fuel
        }
    }
}

struct WhatsNewItem: Identifiable {
    let id = UUID()
    let releases: [Changelog.Release]
}

enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case today, train, body, history, fuel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .train: "Train"
        case .body: "Body"
        case .history: "History"
        case .fuel: "Fuel"
        }
    }
}

/// The five tabs under Grey Ledger's flat bar (spec §7.9, decision 1a): a `TabView` keeps each tab's state, and only the
/// selected tab is on screen (its `.task`s and `.onAppear`s run again when it comes back). The system tab bar is hidden
/// and `EddyTabBar` sits under each tab's screens, below the minimised workout's resume bar. Tapping the selected
/// tab again pops it to its root, or scrolls it to the top when it is already there (`EddyTabStack`).
struct MainTabView: View {
    @Binding var selection: AppTab
    @Environment(AppModel.self) private var app
    /// Counts re-taps of each tab.
    @State private var reselects: [AppTab: Int] = [:]
    @State private var keyboardShown = false

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases) { tab in
                // The bars sit under the tab's screens, not over them: a `safeAreaInset` outside the tab's
                // NavigationStack didn't reach its Lists, so their last rows scrolled under the bar. Stacked, every
                // screen (pushed ones too) ends at the bar's top edge.
                VStack(spacing: 0) {
                    content(tab)
                        .environment(\.eddyTabReselect, reselects[tab, default: 0])
                        .frame(maxHeight: .infinity)
                    // The bars would ride up on the keyboard: hide them while one is shown (the screen takes the room).
                    if !keyboardShown {
                        VStack(spacing: 0) {
                            if app.isWorkoutMinimised, let session = app.activeSession {
                                WorkoutResumeBar(name: session.workout.name, startedAt: session.workout.startedAt,
                                                 rest: app.restTimer.state) { app.presentWorkout() }
                            }
                            EddyTabBar(selection: $selection) { reselects[$0, default: 0] += 1 }
                        }
                        // Over the screen above, so the bar's shadow falls on it.
                        .zIndex(1)
                    }
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(tab)
            }
        }
        .eddyScreen()
        .onChange(of: selection, initial: true) { ScreenTracker.shared.selectedTab = selection.rawValue }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }

    @ViewBuilder
    private func content(_ tab: AppTab) -> some View {
        switch tab {
        case .today: TodayView()
        case .train: TrainView()
        case .body: BodyView()
        case .history: HistoryView()
        case .fuel: FuelView()
        }
    }
}

extension EnvironmentValues {
    /// How many times the tab this view is in was tapped while selected (`MainTabView`).
    @Entry var eddyTabReselect: Int = 0
    /// Bumped when the tab's root should scroll to the top (a re-tap while it shows its root).
    @Entry var eddyScrollToTop: Int = 0
}

/// A tab's navigation stack. Re-tapping the selected tab pops to the root; re-tapping it at the root scrolls the root's
/// list to the top (`scrollsToTopOnTabReselect`), like the system tab bar. The tab view's own state (Train's segment,
/// History's month) lives outside the stack and survives both.
struct EddyTabStack<Root: View>: View {
    @ViewBuilder var root: Root
    @Environment(\.eddyTabReselect) private var reselect
    @State private var path = NavigationPath()
    /// Rebuilds the stack: pops pushes made by `NavigationLink(destination:)`, which the path does not hold.
    @State private var stackId = 0
    @State private var atRoot = true
    @State private var scrollToTop = 0

    var body: some View {
        NavigationStack(path: $path) {
            root
                .environment(\.eddyScrollToTop, scrollToTop)
                .onAppear { atRoot = true }
                .onDisappear { atRoot = false }
        }
        .id(stackId)
        .onChange(of: reselect) {
            if atRoot {
                scrollToTop += 1
            } else if !path.isEmpty {
                path = NavigationPath()
            } else {
                stackId += 1
            }
        }
    }
}

private struct ScrollsToTopOnTabReselect: ViewModifier {
    @Environment(\.eddyScrollToTop) private var request
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: request) {
                withAnimation(reduceMotion ? nil : .default) { position.scrollTo(edge: .top) }
            }
    }
}

extension View {
    /// The tab's main scroll view or list: a re-tap of its tab at the root scrolls it to the top.
    func scrollsToTopOnTabReselect() -> some View {
        modifier(ScrollsToTopOnTabReselect())
    }
}

/// Text-only tabs in `micro`; the active tab is an inverse block. The bar is a card sheet with its edge on top and a
/// soft shadow cast up over the screen (Ledger depth).
struct EddyTabBar: View {
    @Binding var selection: AppTab
    /// The selected tab was tapped again (back to its root).
    var onReselect: (AppTab) -> Void = { _ in }
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tab in
                let active = tab == selection
                Button {
                    if active { onReselect(tab) } else { selection = tab }
                } label: {
                    Text(tab.title)
                        .eddyText(.micro)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(active ? palette.inverseFg : palette.ink2)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if active {
                                EddyShape.tag.fill(palette.inverseBg)
                            }
                        }
                        .frame(minHeight: EddyLayout.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
                // Large text: the labels stop growing at xxxLarge; a long press shows the large content viewer.
                .accessibilityShowsLargeContentViewer()
                .accessibilityIdentifier("tab-\(tab.rawValue)")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .background { EddyBarSurface(edge: .top).ignoresSafeArea(edges: .bottom) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityIdentifier("tabBar")
    }
}
