import SwiftData
import SwiftUI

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
                        NavigationStack { GTGProgramDetailView(program: program) }.notificationPrimer()
                    }
                    .sheet(isPresented: $showNotificationSettings) {
                        NavigationStack { NotificationSettingsView() }.notificationPrimer()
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

enum AppTab: Hashable {
    case today, train, body, history, fuel
}

struct MainTabView: View {
    @Binding var selection: AppTab

    var body: some View {
        TabView(selection: $selection) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) { TodayView() }
            Tab("Train", systemImage: "dumbbell", value: AppTab.train) { TrainView() }
            Tab("Body", systemImage: "figure.arms.open", value: AppTab.body) { BodyView() }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) { HistoryView() }
            Tab("Fuel", systemImage: "fork.knife", value: AppTab.fuel) { FuelView() }
        }
    }
}
