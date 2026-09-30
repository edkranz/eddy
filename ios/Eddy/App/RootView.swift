import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if app.auth.userId == nil {
                SignInView()
            } else {
                MainTabView()
                    .fullScreenCover(isPresented: Binding(get: { app.activeSession != nil }, set: { _ in })) {
                        if let session = app.activeSession {
                            LiveWorkoutView(session: session)
                                .environment(app)
                        }
                    }
            }
        }
        .task(id: app.auth.userId) { await app.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await app.refresh() } }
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
