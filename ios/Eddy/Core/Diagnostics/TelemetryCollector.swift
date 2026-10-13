import Foundation
import Network
import SwiftData
import Synchronization
import UIKit
import UserNotifications

/// Reads a bug report's telemetry off the running app. Synchronous and cheap (a few fetch counts), so it runs at the
/// shake itself, before the report sheet changes what is on screen.
@MainActor
enum TelemetryCollector {
    static func capture(app: AppModel, trigger: BugTelemetry.Trigger, now: Date = .now) -> BugTelemetry {
        let breadcrumbs = Breadcrumbs.snapshot()
        return BugTelemetry(
            capturedAt: now,
            trigger: trigger,
            screen: ScreenTracker.shared.current,
            action: lastAction(breadcrumbs),
            app: appInfo(),
            device: device(appearance: app.defaults.string(forKey: EddyAppearance.storageKey)
                               ?? EddyAppearance.defaultValue.rawValue),
            navigation: navigation(app: app),
            activeWorkout: app.activeSession.map { workout($0, app: app, now: now) },
            sync: BugTelemetry.Sync(
                signedIn: app.auth.userId != nil, syncing: app.isSyncing, lastSyncedAt: app.lastSyncedAt,
                lastError: app.lastSyncError, pendingChanges: LocalStore.pendingChanges(app.context),
                rejectedChanges: LocalStore.rejectedChanges(app.context)),
            settings: settings(app: app, shakeToReport: BugReporter.shakeEnabled(app.defaults)),
            breadcrumbs: breadcrumbs)
    }

    /// The newest breadcrumb that is something the user did (or saw go wrong), not a screen or the app's lifecycle.
    nonisolated static func lastAction(_ breadcrumbs: [Breadcrumb]) -> String? {
        breadcrumbs.last { $0.kind != .screen && $0.kind != .app }?.message
    }

    static func appInfo(bundle: Bundle = .main) -> BugTelemetry.AppInfo {
        BugTelemetry.AppInfo(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            bundleId: bundle.bundleIdentifier ?? "?",
            debugBuild: AppConfig.isDebugBuild)
    }

    static func device(appearance: String) -> BugTelemetry.Device {
        let window = keyWindow()
        let style = window?.traitCollection.userInterfaceStyle ?? UITraitCollection.current.userInterfaceStyle
        let freeBytes = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        return BugTelemetry.Device(
            model: modelIdentifier(),
            simulator: AppConfig.isSimulator,
            os: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            locale: Locale.current.identifier,
            timezone: TimeZone.current.identifier,
            interfaceStyle: style == .dark ? "dark" : "light",
            appearance: appearance,
            dynamicType: dynamicType(UIApplication.shared.preferredContentSizeCategory),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            network: NetworkStatus.shared.current,
            freeDiskMb: freeBytes.map { Int($0 / 1_048_576) })
    }

    static func navigation(app: AppModel) -> BugTelemetry.Navigation {
        let tracker = ScreenTracker.shared
        var depth = 0
        var presented = keyWindow()?.rootViewController?.presentedViewController
        while let vc = presented {
            depth += 1
            presented = vc.presentedViewController
        }
        return BugTelemetry.Navigation(selectedTab: tracker.selectedTab, visible: tracker.visible.map(\.name),
                                       presentedDepth: depth, liveWorkoutShown: app.showsLiveWorkout)
    }

    static func workout(_ session: WorkoutSession, app: AppModel, now: Date) -> BugTelemetry.Workout {
        let state = WorkoutActivityState.make(session: session, timer: app.restTimer.state, hold: app.holdTimer.state,
                                              now: now, formatter: app.formatter,
                                              restAdjustS: app.notificationPrefs.restAdjustS)
        let exercises = session.exercises
        let currentId = state.holdSetId ?? state.nextSetId
        let index = currentId.flatMap { id in
            exercises.firstIndex { wex in session.sets(for: wex).contains { $0.id.wireString == id } }
        }
        let rest = app.restTimer.state
        return BugTelemetry.Workout(
            id: session.workout.id.wireString,
            name: session.workout.name,
            startedAt: session.workout.startedAt,
            elapsedS: Int(now.timeIntervalSince(session.workout.startedAt)),
            plannedWorkoutId: session.workout.plannedWorkoutId?.wireString,
            minimised: app.isWorkoutMinimised,
            exercises: exercises.map { wex in
                BugTelemetry.WorkoutExercise(
                    name: session.crumbName(wex), superset: wex.superset,
                    sets: session.sets(for: wex).map {
                        BugTelemetry.WorkoutSet(type: $0.setType.rawValue, side: $0.setSide?.rawValue,
                                                done: $0.isCompleted, skipped: session.skippedSetIds.contains($0.id))
                    })
            },
            setsDone: state.completedSets,
            setsTotal: state.totalSets,
            setsSkipped: session.skippedSetIds.count,
            currentExercise: currentId == nil ? nil : state.exerciseName,
            currentExerciseIndex: index,
            currentSet: currentId == nil ? nil : state.setLabel,
            supersets: Array(Set(exercises.compactMap(\.superset))).sorted(),
            rest: BugTelemetry.Rest(running: rest.isRunning(at: now), paused: rest.isPaused,
                                    remainingS: Int(rest.remaining(at: now).rounded()),
                                    totalS: Int(rest.totalSeconds.rounded())),
            hold: hold(app.holdTimer),
            liveActivity: BugTelemetry.LiveActivity(
                enabledInSettings: app.notificationPrefs.showsWorkoutActivity,
                allowedBySystem: app.permissions.liveActivitiesEnabled,
                active: app.workoutActivity.activityId != nil,
                id: app.workoutActivity.activityId))
    }

    static func hold(_ timer: HoldTimerController) -> BugTelemetry.Hold? {
        let state = timer.state
        guard let phase = state.phase else { return nil }
        let name = switch phase {
        case .countdown: "countdown"
        case .holding: "holding"
        case .switching: "switching"
        }
        return BugTelemetry.Hold(phase: name, setId: state.currentSetId?.wireString, segment: state.index + 1,
                                 segments: state.segments.count, exercise: timer.exerciseName)
    }

    static func settings(app: AppModel, shakeToReport: Bool) -> BugTelemetry.Settings {
        let s = app.settingsSnapshot
        let prefs = s.notificationPrefs
        let enabled = [prefs.workoutReminders ? "reminders" : nil, prefs.planReady ? "plan-ready" : nil,
                       prefs.personalRecords ? "prs" : nil, prefs.gtgEnabled ? "gtg" : nil].compactMap { $0 }
        return BugTelemetry.Settings(
            units: s.units.rawValue,
            timeZone: s.timeZone.identifier,
            tracksRir: s.tracksRIR,
            defaultRestS: s.defaultRestS,
            holdCountdownS: s.holdCountdownS,
            notifications: prefs.enabled ? (enabled.isEmpty ? "on" : enabled.joined(separator: " ")) : "off",
            notificationPermission: permission(app.permissions.snapshot.status),
            restAlert: prefs.restAlert.rawValue,
            workoutLiveActivity: prefs.liveActivity,
            sounds: FeedbackSettings.soundsEnabled(app.defaults),
            haptics: FeedbackSettings.hapticsEnabled(app.defaults),
            shakeToReport: shakeToReport)
    }

    // MARK: - Device details

    /// `iPhone17,1`. The Simulator reports the Mac's architecture; it names the simulated model in its environment.
    static func modelIdentifier() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// `UICTContentSizeCategoryL` → `L`; `…AccessibilityM` → `AccessibilityM`.
    static func dynamicType(_ category: UIContentSizeCategory) -> String {
        let raw = category.rawValue
        let prefix = "UICTContentSizeCategory"
        return raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
    }

    static func permission(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not-determined"
        case .denied: "denied"
        case .authorized: "authorized"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
    }

    static func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows).filter { !($0 is BugReportWindow) }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }
}

/// The network path as last seen, for bug reports. One `NWPathMonitor`, started at launch; reading it costs nothing.
final class NetworkStatus: Sendable {
    static let shared = NetworkStatus()

    private let monitor = NWPathMonitor()
    private let state = Mutex<(started: Bool, value: String)>((false, "unknown"))

    var current: String { state.withLock { $0.value } }

    func start() {
        let first = state.withLock { s in
            defer { s.started = true }
            return !s.started
        }
        guard first else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            let value = Self.describe(path)
            self?.state.withLock { $0.value = value }
        }
        monitor.start(queue: DispatchQueue(label: "au.eddy.network-status", qos: .utility))
    }

    private static func describe(_ path: NWPath) -> String {
        guard path.status == .satisfied else { return "offline" }
        if path.usesInterfaceType(.wifi) { return "wifi" }
        if path.usesInterfaceType(.cellular) { return "cellular" }
        if path.usesInterfaceType(.wiredEthernet) { return "wired" }
        return "other"
    }
}
