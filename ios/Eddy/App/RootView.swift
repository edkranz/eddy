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

    var body: some View {
        Group {
            if app.auth.userId == nil {
                SignInView()
            } else {
                MainTabView(selection: $tab)
                    .notificationPrimer()
                    .task {
                        // M6: ask once on a device with Apple Health (UI tests: only with -eddy-ui-health).
                        showHealthOnboarding = app.health.isAvailable && !app.health.hasRequestedAuthorization
                            && !healthOnboardingDismissed
                    }
                    .sheet(isPresented: $showHealthOnboarding) {
                        // The notification explanation waits until Health onboarding is done.
                        HealthOnboardingView().notificationPrimer(presents: false).environment(app)
                    }
                    .fullScreenCover(isPresented: Binding(get: { app.activeSession != nil }, set: { _ in })) {
                        if let session = app.activeSession {
                            LiveWorkoutView(session: session)
                                .environment(app)
                        }
                    }
                    .sheet(item: $routedProgram) { program in
                        NavigationStack { GTGProgramDetailView(program: program) }
                            .notificationPrimer()
                            .presentationBackground(.paper)
                    }
                    .sheet(isPresented: $showNotificationSettings) {
                        NavigationStack { NotificationSettingsView() }
                            .notificationPrimer()
                            .presentationBackground(.paper)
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
            switch phase {
            case .active:
                Task {
                    await app.refresh()
                    // M6: new runs and weigh-ins from Apple Health (a no-op until Health is connected).
                    if app.auth.userId != nil { await app.health.importAndSync() }
                }
            case .background:
                if app.health.hasRequestedAuthorization || app.hasActiveGTGPrograms || app.watchesForPlans {
                    BackgroundRefresh.schedule()
                }
            default:
                break
            }
        }
    }

    /// A notification tap (spec §10.2): the live workout shows itself while open.
    private func follow(_ route: AppRoute) {
        switch route {
        case .today:
            tab = .today
        case .liveWorkout:
            break
        case .gtgProgram(let id):
            tab = .today
            routedProgram = try? GTGProgram.find(id: id, in: app.context)
        case .notificationSettings:
            showNotificationSettings = true
        }
    }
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

/// The five tabs under Grey Ledger's flat bar (spec §7.9, decision 1a). Each tab is built the first time it is shown
/// and then kept alive (like `TabView`), so its navigation stack and scroll position survive switching tabs. Tapping
/// the tab that is already selected rebuilds it, back at its root and scrolled to the top (the system tab bar's
/// "re-tap pops to root").
struct MainTabView: View {
    @Binding var selection: AppTab
    @State private var loaded: Set<AppTab> = [.today]
    /// Bumped by a re-tap: a new identity resets the tab's navigation stack and scroll position.
    @State private var generations: [AppTab: Int] = [:]
    @State private var keyboardShown = false

    var body: some View {
        ZStack {
            ForEach(AppTab.allCases) { tab in
                if loaded.contains(tab) {
                    content(tab)
                        .id(generations[tab, default: 0])
                        .opacity(selection == tab ? 1 : 0)
                        .allowsHitTesting(selection == tab)
                        .accessibilityHidden(selection != tab)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !keyboardShown {
                EddyTabBar(selection: $selection) { tab in
                    generations[tab, default: 0] += 1
                }
            }
        }
        .eddyScreen()
        .onChange(of: selection, initial: true) { _, tab in loaded.insert(tab) }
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

/// Text-only tabs in `micro`; the active tab is an inverse block. A `rule` hairline on top, paper behind.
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
                        .background(active ? palette.inverseBg : Color.clear)
                        .frame(minHeight: EddyLayout.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .background(palette.paper)
        .overlay(alignment: .top) { EddyRule(.rule) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabBar")
    }
}
