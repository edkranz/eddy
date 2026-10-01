import Foundation
import SwiftData
import UserNotifications

extension AppModel {
    /// Must run during launch (AppModel is created as @State in EddyApp), so actions tapped while the app was not
    /// running are delivered. The app's only notification-center delegate.
    func installGTGNotificationDelegate() {
        let delegate = GTGNotificationDelegate(container: container) { [weak self] in
            await self?.syncAfterGTGLog()
        }
        gtgDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
    }

    /// Spec §6: push the logged set now (the store already claimed this account's rows, so it syncs as this user).
    func syncAfterGTGLog() async {
        await refresh(afterLocalChange: true)
    }

    /// BGAppRefresh (shared with M6's Health import): import/sync, then top the 72h GTG schedule up.
    func handleAppRefresh() async {
        if health.hasRequestedAuthorization {
            await health.backgroundRefresh()   // imports, syncs and schedules the next refresh
        } else {
            BackgroundRefresh.schedule()
            await refresh()
        }
        await gtg.reschedule()
    }

    /// True when a GTG program can prompt, so the app asks for background refresh even without Apple Health.
    var hasActiveGTGPrograms: Bool {
        ((try? context.fetchCount(FetchDescriptor<GTGProgram>(
            predicate: #Predicate { $0.active == true && $0.deletedAt == nil }))) ?? 0) > 0
    }
}
