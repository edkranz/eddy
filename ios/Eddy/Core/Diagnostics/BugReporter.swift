import SwiftUI
import UIKit

/// Shake to report a bug (Settings › About › Shake to report a bug, off by default; this iPhone only), and Settings ›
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

    private var shakeGate = ShakeGate()

    var isPresented: Bool { window != nil }

    /// Called once at launch (`EddyApp`).
    func attach(_ app: AppModel) {
        self.app = app
        NetworkStatus.shared.start()
        Breadcrumbs.add(.app, "Launched")
        if app.isUITesting, ProcessInfo.processInfo.arguments.contains(Self.launchArgument) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.present(trigger: .settings)
            }
        }
    }

    /// A shake anywhere in the app (`UIWindow.motionEnded`). Ignored while the report is up, signed out, or switched off.
    /// One jolt is not enough (a phone carried around the gym shakes by itself): it takes two shakes within a few seconds.
    func deviceShaken(at now: Date = Date()) {
        guard let app, !isPresented, app.auth.userId != nil, Self.shakeEnabled(app.defaults),
              UIApplication.shared.applicationState == .active else { return }
        guard shakeGate.register(at: now) else { return }
        present(trigger: .shake)
    }

    /// Captures the telemetry now, then shows the report sheet over everything.
    func present(trigger: BugTelemetry.Trigger) {
        guard let app, !isPresented,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
        let telemetry = TelemetryCollector.capture(app: app, trigger: trigger)
        // After the capture, so the report's `action` is what the user was doing, not the shake.
        Breadcrumbs.add(.app, trigger == .shake ? "Shake: report a bug" : "Report a bug")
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

/// Asks for a deliberate shake: the second of two within `window` seconds fires; a lone shake only arms the gate.
struct ShakeGate {
    static let window: TimeInterval = 6
    private var armedAt: Date?

    /// True when this shake completes a double shake.
    mutating func register(at now: Date) -> Bool {
        if let armedAt, now >= armedAt, now.timeIntervalSince(armedAt) <= Self.window {
            self.armedAt = nil
            return true
        }
        armedAt = now
        return false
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

extension UIWindow {
    /// Shake to report a bug. Every window of the app is a `UIWindow` made by SwiftUI, so an override in a subclass
    /// would never run; the motion reaches the key window through the responder chain.
    override open func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        guard motion == .motionShake else { return }
        BugReporter.shared.deviceShaken()
    }
}
