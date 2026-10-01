import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HealthDefaults.requested) private var healthRequested = false
    @AppStorage(HealthDefaults.onboardingDismissed) private var healthOnboardingDismissed = false
    @State private var showHealthOnboarding = false

    var body: some View {
        Group {
            if app.auth.userId == nil {
                SignInView()
            } else {
                MainTabView()
                    .task {
                        // M6: ask once on a device with Apple Health (never in UI tests: the service is disabled there).
                        showHealthOnboarding = app.health.isAvailable && !healthRequested && !healthOnboardingDismissed
                    }
                    .sheet(isPresented: $showHealthOnboarding) { HealthOnboardingView().environment(app) }
                    .fullScreenCover(isPresented: Binding(get: { app.activeSession != nil }, set: { _ in })) {
                        if let session = app.activeSession {
                            LiveWorkoutView(session: session)
                                .environment(app)
                        }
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
                if app.health.hasRequestedAuthorization || app.hasActiveGTGPrograms { BackgroundRefresh.schedule() }
            default:
                break
            }
        }
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") { TodayView() }
            Tab("Train", systemImage: "dumbbell") { TrainView() }
            Tab("Body", systemImage: "figure.arms.open") { BodyView() }
            Tab("History", systemImage: "clock.arrow.circlepath") { HistoryView() }
            Tab("Fuel", systemImage: "fork.knife") { FuelView() }
        }
    }
}
