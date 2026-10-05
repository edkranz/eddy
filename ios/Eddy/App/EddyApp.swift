import SwiftData
import SwiftUI

@main
struct EddyApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        let app = app
        WindowGroup {
            RootView()
                .modifier(GTGLifecycleModifier())
                .environment(app)
                .modelContainer(app.container)
                // UI tests get a throwaway suite, so @AppStorage flags never leak between runs.
                .defaultAppStorage(app.defaults)
        }
        // M6: imports from Apple Health and syncs while in the background (Info.plist BGTaskSchedulerPermittedIdentifiers).
        // M8: the same task tops up the 72h GTG notification schedule.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await app.handleAppRefresh()
        }
    }
}
