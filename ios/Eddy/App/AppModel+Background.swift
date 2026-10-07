import Foundation
import UIKit

/// `UIApplication`'s background-task assertion, behind a protocol so tests can see it begin, end and expire.
@MainActor
protocol BackgroundTaskAsserting: AnyObject {
    /// Asks iOS for time to finish `name` after the app leaves the foreground (or after a notification action or Live
    /// Activity button returns). `expiration` runs on the main actor when that time is up; it must end the assertion.
    func begin(name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    func end(_ identifier: UIBackgroundTaskIdentifier)
}

@MainActor
final class SystemBackgroundTasks: BackgroundTaskAsserting {
    func begin(name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: expiration)
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// UI-test mode and previews: no assertion.
@MainActor
final class NoBackgroundTasks: BackgroundTaskAsserting {
    func begin(name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier { .invalid }
    func end(_ identifier: UIBackgroundTaskIdentifier) {}
}

/// A task run under a background-task assertion (`AppModel.runInBackgroundTask`). A value type on purpose (see
/// `NotificationCoordinator.PendingReschedule`).
struct BackgroundWork {
    var task: Task<Void, Never>?
    var assertion: UIBackgroundTaskIdentifier
}

/// Battery and background launches: work a notification action, a Live Activity button or BGAppRefresh starts must not
/// keep iOS waiting. The local write and the reschedule happen before the handler returns; the network push runs
/// after it, under a background-task assertion, and is cancelled (its rows stay queued for the next sync) when iOS
/// says the time is up, instead of the app being killed mid-request or held awake on a dead connection.
extension AppModel {
    /// Pushes local changes (and pulls) without making the caller wait. A notification action or Live Activity button
    /// returns to iOS at once; the push finishes under a background-task assertion, so it is not cut off when the app
    /// is suspended (or the user leaves it right after an edit). `reschedulesAfterPull`: when the push pulled rows,
    /// the notifications are rescheduled again (a set logged on another device moves the GTG prompts) — for the
    /// background paths, where no view is there to notice the pulled rows.
    @discardableResult
    func pushInBackground(reason: String, reschedulesAfterPull: Bool = true) -> Task<Void, Never> {
        runInBackgroundTask("eddy.push.\(reason)") { [weak self] in
            guard let self else { return }
            await self.refresh(afterLocalChange: true)
            guard reschedulesAfterPull, !Task.isCancelled, (self.syncEngine?.lastReport?.pulled ?? 0) > 0 else { return }
            await self.notifications.rescheduleAll(reason: "\(reason) pull")
        }
    }

    /// Runs `work` in a task under a background-task assertion, ended when the work finishes. On expiration the task
    /// and any sync in flight are cancelled and the assertion ends at once.
    @discardableResult
    func runInBackgroundTask(_ name: String, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let key = nextBackgroundWorkKey
        nextBackgroundWorkKey += 1
        let assertion = backgroundTasks.begin(name: name) { [weak self] in
            guard let self else { return }
            self.backgroundWork[key]?.task?.cancel()
            self.cancelNetworkWork()
            self.endBackgroundWork(key)
        }
        backgroundWork[key] = BackgroundWork(task: nil, assertion: assertion)
        let task = Task { @MainActor [weak self] in
            await work()
            self?.endBackgroundWork(key)
        }
        // The expiration may have fired already (iOS gave no time at all): the entry is gone, so the task is cancelled.
        if backgroundWork[key] != nil {
            backgroundWork[key]?.task = task
        } else {
            task.cancel()
        }
        return task
    }

    /// Ends a background work's assertion once: whichever of the work's end and the expiration comes first.
    private func endBackgroundWork(_ key: Int) {
        guard let work = backgroundWork.removeValue(forKey: key) else { return }
        backgroundTasks.end(work.assertion)
    }

    /// Waits for every background push in flight (tests).
    func backgroundWorkSettled() async {
        while let task = backgroundWork.values.compactMap(\.task).first {
            await task.value
        }
    }
}
