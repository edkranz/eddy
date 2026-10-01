import BackgroundTasks
import Foundation

/// BGAppRefresh: imports from Health and syncs roughly hourly while the app is in the background.
enum BackgroundRefresh {
    /// Must match Info.plist BGTaskSchedulerPermittedIdentifiers.
    static let identifier = "au.eddy.app.refresh"

    static func schedule(after interval: TimeInterval = 60 * 60) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date.now.addingTimeInterval(interval)
        try? BGTaskScheduler.shared.submit(request)
    }
}
