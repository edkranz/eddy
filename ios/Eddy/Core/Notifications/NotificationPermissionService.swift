import ActivityKit
import Foundation
import Observation
import UserNotifications

/// Why Eddy wants notifications right now; the explanation screen words itself by it.
enum NotificationPermissionReason: String, Sendable, Identifiable {
    case workout, gtgProgram, reminder, settings
    var id: String { rawValue }

    var message: String {
        switch self {
        case .workout: "Eddy tells you when your rest is over, even with the phone locked."
        case .gtgProgram: "Grease-the-groove prompts arrive as notifications you log from the lock screen."
        case .reminder: "Your agent set a reminder for a planned workout. Eddy needs notifications to send it."
        case .settings: "Eddy sends rest alerts, workout reminders and grease-the-groove prompts."
        }
    }
}

/// The one place Eddy asks iOS for notification permission (notifications spec §5.3), and the current permission
/// state for the Notifications screen. Never asks at launch: callers ask at a meaningful moment through
/// `requestIfUndetermined(reason:)`, which first shows a one-screen explanation ("Turn on" / "Not now").
@MainActor
@Observable
final class NotificationPermissionService {
    private(set) var snapshot = NotificationSettingsSnapshot()
    private(set) var liveActivitiesEnabled = true
    /// False until iOS's settings were read once; until then `snapshot` is a placeholder, not what iOS last said.
    @ObservationIgnored private var hasRead = false
    /// Set when the explanation screen should show; the top primer host presents it.
    var pendingExplanation: NotificationPermissionReason?

    /// A screen that can show (or hold back) the explanation (`NotificationPrimerModifier`).
    struct PrimerHost: Equatable, Sendable {
        let id: UUID
        let presents: Bool
    }

    /// Hosts on screen, the most recently shown last. Only the last one may present the explanation.
    private(set) var primerHosts: [PrimerHost] = []

    @ObservationIgnored private let center: any NotificationCenterClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let readsActivities: Bool
    /// Called after the state changed (permission changes trigger `rescheduleAll`).
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// "Not now" waits this long before the explanation shows again.
    static let notNowInterval: TimeInterval = 7 * 86_400
    nonisolated static let notNowUntilKey = "notifications.permission.notNowUntil"

    init(center: any NotificationCenterClient, defaults: UserDefaults, readsActivities: Bool = true,
         clock: @escaping () -> Date = { .now }) {
        self.center = center
        self.defaults = defaults
        self.readsActivities = readsActivities
        self.clock = clock
    }

    @ObservationIgnored private var refreshing: Task<Void, Never>?

    /// Re-reads iOS's settings; on scene activation and after a request. A call while a read is in flight joins it
    /// (launch triggers it from sign-in and activation at once).
    func refresh() async {
        if let refreshing {
            await refreshing.value
            return
        }
        let task = Task { @MainActor in await self.read() }
        refreshing = task
        await task.value
        refreshing = nil
    }

    private func read() async {
        let next = await center.settingsSnapshot()
        let activities = readsActivities ? ActivityAuthorizationInfo().areActivitiesEnabled : true
        // The first read only sets the baseline: compared with the placeholder snapshot it always "changed", and its
        // reschedule raced the launch's own (sign-in and activation already reschedule with the real settings).
        let changed = hasRead && (next != snapshot || activities != liveActivitiesEnabled)
        hasRead = true
        snapshot = next
        liveActivitiesEnabled = activities
        if changed { onChange?() }
    }

    /// Follows `activityEnablementUpdates` for as long as the calling task runs.
    func observeLiveActivityEnablement() async {
        guard readsActivities else { return }
        for await enabled in ActivityAuthorizationInfo().activityEnablementUpdates {
            guard enabled != liveActivitiesEnabled else { continue }
            liveActivitiesEnabled = enabled
            onChange?()
        }
    }

    /// Asks iOS directly ("Turn on" on the explanation screen, "Show on lock screen" for provisional permission).
    @discardableResult
    func request() async -> Bool {
        pendingExplanation = nil
        let granted = await center.requestAuthorization()
        await read()   // not an in-flight read from before the answer
        return granted
    }

    /// The four former call sites (workout start, guided cues, GTG reschedule, GTG editor) come through here. Shows the
    /// explanation only while permission is undecided and "Not now" has not been tapped in the last 7 days.
    func requestIfUndetermined(reason: NotificationPermissionReason) async {
        if snapshot.status == .notDetermined { await refresh() }
        guard snapshot.status == .notDetermined, pendingExplanation == nil else { return }
        if let until = defaults.object(forKey: Self.notNowUntilKey) as? Date, until > clock() { return }
        pendingExplanation = reason
    }

    func pushPrimerHost(_ id: UUID, presents: Bool) {
        primerHosts.removeAll { $0.id == id }
        primerHosts.append(PrimerHost(id: id, presents: presents))
    }

    func popPrimerHost(_ id: UUID) {
        primerHosts.removeAll { $0.id == id }
    }

    /// `id` is the top host and shows the explanation (not a blocker).
    func presentsPrimer(_ id: UUID) -> Bool {
        guard let top = primerHosts.last else { return false }
        return top.id == id && top.presents
    }

    func notNow() {
        pendingExplanation = nil
        defaults.set(clock().addingTimeInterval(Self.notNowInterval), forKey: Self.notNowUntilKey)
    }
}
