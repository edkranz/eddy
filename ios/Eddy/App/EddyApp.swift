import SwiftData
import SwiftUI

@main
struct EddyApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .modelContainer(app.container)
        }
    }
}
