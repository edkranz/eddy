import SwiftUI
import UIKit

/// Three-finger swipe to report a bug (Settings › About › Three-finger swipe to report a bug, off by default; this iPhone only), and Settings ›
/// Report a bug…. Either one captures the telemetry first, then shows the report sheet in a window of its own above
/// the app's, so it comes up over whatever is showing (a sheet, the live workout's cover) without touching the app's
/// own presentations, and goes with that window when it closes.
@MainActor
final class BugReporter {
    static let shared = BugReporter()

    static let shakeKey = "eddy.bugReport.shake"
    /// UI tests and screenshots: open the report sheet at launch.
    static let launchArgument = "-eddy-ui-bug-report"

    static func shakeEnabled(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: shakeKey) as? Bool ?? false
    }

    private weak var app: AppModel?
    private var window: BugReportWindow?
    /// The app's key window before the report's took over; key again when the report closes.
    private weak var previousKey: UIWindow?

    var isPresented: Bool { window != nil }

    /// Called once at launch (`EddyApp`).
    func attach(_ app: AppModel) {
        self.app = app
        NetworkStatus.shared.start()
        SwipeToReport.shared.start()
        Breadcrumbs.add(.app, "Launched")
        if app.isUITesting, ProcessInfo.processInfo.arguments.contains(Self.launchArgument) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.present(trigger: .settings)
            }
        }
    }

    /// A three-finger swipe anywhere in the app (`SwipeToReport`). Ignored while the report is up, signed out, or
    /// switched off.
    func deviceSwiped() {
        guard let app, !isPresented, app.auth.userId != nil, Self.shakeEnabled(app.defaults),
              UIApplication.shared.applicationState == .active else { return }
        present(trigger: .swipe)
    }

    /// Captures the telemetry now, then shows the report sheet over everything.
    func present(trigger: BugTelemetry.Trigger) {
        guard let app, !isPresented,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
        let telemetry = TelemetryCollector.capture(app: app, trigger: trigger)
        // After the capture, so the report's `action` is what the user was doing, not the swipe.
        Breadcrumbs.add(.app, trigger == .swipe ? "Swipe: report a bug" : "Report a bug")
        let api: any BugReportAPI = app.isUITesting ? UITestBugReportService() : app.api
        let model = BugReportModel(telemetry: telemetry, api: api, defaults: app.defaults)
        previousKey = scene.windows.first(where: \.isKeyWindow)
        let window = BugReportWindow(windowScene: scene)
        let host = UIHostingController(rootView: BugReportHost(model: model) { [weak self] in self?.dismissed() }
            .eddyThemeRoot()
            .environment(app)
            .defaultAppStorage(app.defaults))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.backgroundColor = .clear
        // Above the app's windows and its keyboard, below system alerts.
        window.windowLevel = .alert - 1
        window.makeKeyAndVisible()
        self.window = window
    }

    private func dismissed() {
        window?.isHidden = true
        window = nil
        previousKey?.makeKey()
    }
}

/// Recognises the three-finger swipe on every app window. A pan with exactly three touches, because a three-finger
/// `UISwipeGestureRecognizer` is easily starved by scroll views and the system's own three-finger gestures. It never
/// cancels or delays touches, so scrolling and taps behave as before.
@MainActor
final class SwipeToReport: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeToReport()

    /// Sideways travel (points) that counts, and it must clearly beat the vertical travel.
    nonisolated static func isHorizontalSwipe(_ translation: CGPoint) -> Bool {
        abs(translation.x) >= 60 && abs(translation.x) > abs(translation.y) * 1.2
    }

    private var observing = false

    /// Called once at launch: covers the windows that exist now and every one that appears later.
    func start() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        for name in [UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeKeyNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? UIWindow else { return }
                MainActor.assumeIsolated { SwipeToReport.shared.install(on: window) }
            }
        }
        for name in [UIScene.didActivateNotification, UIApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SwipeToReport.shared.installOnAllWindows() }
            }
        }
        installOnAllWindows()
    }

    func installOnAllWindows() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows { install(on: window) }
        }
    }

    func install(on window: UIWindow) {
        guard !(window is BugReportWindow),
              !(window.gestureRecognizers ?? []).contains(where: { $0 is ReportSwipeRecognizer }) else { return }
        let swipe = ReportSwipeRecognizer(target: self, action: #selector(panned(_:)))
        swipe.minimumNumberOfTouches = 3
        swipe.maximumNumberOfTouches = 3
        swipe.cancelsTouchesInView = false
        swipe.delaysTouchesBegan = false
        swipe.delaysTouchesEnded = false
        swipe.delegate = self
        window.addGestureRecognizer(swipe)
    }

    @objc private func panned(_ pan: ReportSwipeRecognizer) {
        guard pan.state == .changed || pan.state == .ended, !pan.fired,
              Self.isHorizontalSwipe(pan.translation(in: pan.view)) else { return }
        pan.fired = true
        BugReporter.shared.deviceSwiped()
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// The three-finger pan; `fired` makes one swipe report once however long the fingers keep moving.
final class ReportSwipeRecognizer: UIPanGestureRecognizer {
    var fired = false
    override func reset() {
        super.reset()
        fired = false
    }
}

/// The report's own window (`BugReporter`). Its type tells the telemetry to look past it for the app's.
final class BugReportWindow: UIWindow {}

/// The report window's root: nothing but the sheet, presented as soon as the window shows.
private struct BugReportHost: View {
    let model: BugReportModel
    let onDismiss: () -> Void
    @State private var isPresented = false

    var body: some View {
        Color.clear
            .ignoresSafeArea()
            .eddySheet(isPresented: $isPresented, onDismiss: onDismiss) {
                BugReportView(model: model)
            }
            .onAppear { isPresented = true }
    }
}
