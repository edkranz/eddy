import SwiftUI
import UIKit

/// Settings → "Sounds" and "Haptics": device-local switches in UserDefaults (never synced), both on by default.
/// Nonisolated, so notification content built off the main actor can read them.
enum FeedbackSettings {
    /// The same key as `SoundEffects.enabledKey` (`FeedbackSettingsTests` checks it).
    static let soundsKey = "eddy.sounds.enabled"
    static let hapticsKey = "eddy.haptics.enabled"

    static func soundsEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: soundsKey) as? Bool ?? true
    }

    static func hapticsEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hapticsKey) as? Bool ?? true
    }
}

/// Haptics for code paths without a view (Live Activity buttons and notification actions handled while the app is
/// open). Views use `.sensoryFeedback` (`View.loggedHaptic`, `View.successHaptic`).
@MainActor
enum Haptics {
    /// Pause between the rigid tap and the light echo of "logged".
    static let echoDelay: Duration = .milliseconds(70)

    /// A set or GTG set logged: a crisp rigid tap, then a light echo.
    static func logged() {
        guard FeedbackSettings.hapticsEnabled() else { return }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 1)
        Task { @MainActor in
            try? await Task.sleep(for: echoDelay)
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        }
    }

    /// Rest over, workout finished.
    static func success() {
        guard FeedbackSettings.hapticsEnabled() else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Sound and haptic together for paths that are not a view's own button. Only while the app is in the foreground:
/// a lock-screen tap runs in the background, where the Live Activity's update is the feedback.
@MainActor
enum Feedback {
    static var appIsActive: Bool { UIApplication.shared.applicationState == .active }

    static func setLogged() {
        guard appIsActive else { return }
        Haptics.logged()
        SoundEffects.shared.play(.setLogged)
    }

    static func gtgLogged() {
        guard appIsActive else { return }
        Haptics.logged()
        SoundEffects.shared.play(.gtgLogged)
    }

    static func restDone() {
        guard appIsActive else { return }
        Haptics.success()
        SoundEffects.shared.play(.restDone)
    }

    static func workoutDone() {
        guard appIsActive else { return }
        Haptics.success()
        SoundEffects.shared.play(.workoutDone)
    }
}

extension View {
    /// The "logged" haptic (a crisp rigid tap) when `trigger` changes and `condition` holds, if Haptics is on.
    func loggedHaptic<T: Equatable>(trigger: T, condition: @escaping (T, T) -> Bool = { _, _ in true }) -> some View {
        sensoryFeedback(.impact(flexibility: .rigid, intensity: 1), trigger: trigger) { old, new in
            FeedbackSettings.hapticsEnabled() && condition(old, new)
        }
    }

    /// The success haptic when `trigger` changes and `condition` holds, if Haptics is on.
    func successHaptic<T: Equatable>(trigger: T, condition: @escaping (T, T) -> Bool = { _, _ in true }) -> some View {
        sensoryFeedback(.success, trigger: trigger) { old, new in
            FeedbackSettings.hapticsEnabled() && condition(old, new)
        }
    }
}
