import SwiftData
import SwiftUI

@main
struct EddyApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        let app = app
        WindowGroup {
            RootView()
                .environment(app)
                .modelContainer(app.container)
        }
        // M6: imports from Apple Health and syncs while in the background (Info.plist BGTaskSchedulerPermittedIdentifiers).
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await app.health.backgroundRefresh()
        }
    }
}
