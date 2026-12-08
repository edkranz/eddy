import SwiftData
import SwiftUI

@main
struct EddyApp: App {
    /// `AppModel.shared`, so Live Activity buttons and notification actions reach the same model after a cold
    /// background launch.
    @State private var app = AppModel.shared

    init() {
        // Notifications §8.2: the Live Activity intents run in this process and call the app through the router.
        LiveWorkoutCommandRouter.handler = AppModel.shared
        // Three-finger swipe to report a bug, and the breadcrumbs and network status its telemetry reads.
        BugReporter.shared.attach(AppModel.shared)
    }

    var body: some Scene {
        let app = app
        WindowGroup {
            RootView()
                .modifier(NotificationLifecycleModifier())
                // Grey Ledger: Settings → Appearance (Book by default), JetBrains Mono, ink tint, UIKit bars.
                .eddyThemeRoot(onShare: { app.redrawLiveActivities() })
                .environment(app)
                .modelContainer(app.container)
                // UI tests get a throwaway suite, so @AppStorage flags never leak between runs.
                .defaultAppStorage(app.defaults)
        }
        // M6: imports from Apple Health and syncs while in the background (Info.plist BGTaskSchedulerPermittedIdentifiers).
        // M8 and notifications §10.3: the same task recomputes every notification and looks for new plans.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await app.handleAppRefresh()
        }
    }
}
