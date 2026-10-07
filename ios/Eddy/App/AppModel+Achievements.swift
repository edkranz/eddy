import Foundation
import UIKit

/// Live PR toasts and notifications (`PRTracker`): the settings and feedback they use, and the session hook.
extension AppModel {
    /// Called once from `init`.
    func configureAchievements() {
        achievements.environment = PRTrackerEnvironment(
            isEnabled: { [weak self] in self?.notificationPrefs.personalRecords ?? true },
            isAppActive: { UIApplication.shared.applicationState == .active },
            canNotify: { [weak self] in
                guard let self else { return false }
                return notificationPrefs.sendsPersonalRecords && permissions.snapshot.canSchedule
                    && NotificationDeviceSettings.deliversOnThisDevice(defaults)
            },
            eddySound: { FeedbackSettings.soundsEnabled() },
            formatter: { [weak self] in self?.formatter ?? UnitFormatter(system: .metric) },
            celebrate: { toast in
                // After the set's own pop and tap: the PR sound and the success haptic (Settings › Sounds, Haptics).
                SoundEffects.shared.play(.prHit)
                Haptics.success()
                // Queued, so the checkbox's own announcement is not cut off.
                UIAccessibility.post(notification: .announcement, argument: NSAttributedString(
                    string: toast.announcement, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
            })
    }

    /// A live workout started or resumed: its exercises' history starts loading (an exercise added later, when it is
    /// added), and its ticks reach the tracker.
    func attachAchievements(_ session: WorkoutSession) {
        achievements.begin(session)
        let onChange = session.onChange
        session.onChange = { [weak self, weak session] in
            onChange?()
            // The session's exercises are cached per change, which the screen reads anyway; known ones are skipped.
            if let self, let session { achievements.prepare(session.exercises.map(\.exerciseId)) }
        }
        session.onSetCompletionChanged = { [weak self, weak session] set in
            guard let self, let session else { return }
            achievements.setCompletionChanged(set, in: session)
        }
    }
}
