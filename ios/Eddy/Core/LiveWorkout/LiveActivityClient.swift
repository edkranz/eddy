import ActivityKit
import Foundation

/// One Live Activity as the controllers see it.
struct LiveActivityInfo<Attributes: ActivityAttributes> {
    let id: String
    let attributes: Attributes
    let state: ActivityState
    let content: Attributes.ContentState

    /// On screen and updatable. An ended activity ("Workout done", removed later by its dismissal policy) or a
    /// dismissed one (swiped away, or removed by iOS) is never adopted, updated or ended again.
    var isLive: Bool { state == .active || state == .stale }
}

/// The ActivityKit calls the Live Activity controllers make, as closures so their order can be tested against a
/// fake (`LiveActivityControllerTests`). `.live` is ActivityKit itself.
@MainActor
struct LiveActivityClient<Attributes: ActivityAttributes> where Attributes.ContentState: Sendable {
    var activities: @MainActor () -> [LiveActivityInfo<Attributes>]
    /// Starts an activity (foreground only) and returns its id.
    var request: @MainActor (Attributes, ActivityContent<Attributes.ContentState>) throws -> String
    var update: @MainActor (String, ActivityContent<Attributes.ContentState>) async -> Void
    var end: @MainActor (String, ActivityContent<Attributes.ContentState>?, ActivityUIDismissalPolicy) async -> Void

    static var live: Self {
        Self(activities: { LiveActivityKit<Attributes>.activities() },
             request: { attributes, content in try LiveActivityKit<Attributes>.request(attributes, content) },
             update: { id, content in await LiveActivityKit<Attributes>.update(id, content) },
             end: { id, content, policy in await LiveActivityKit<Attributes>.end(id, content, policy) })
    }
}

/// ActivityKit, nonisolated: an `Activity` isn't Sendable, so each call looks it up by id and keeps it local.
private enum LiveActivityKit<Attributes: ActivityAttributes> where Attributes.ContentState: Sendable {
    nonisolated static func activities() -> [LiveActivityInfo<Attributes>] {
        Activity<Attributes>.activities.map {
            LiveActivityInfo(id: $0.id, attributes: $0.attributes, state: $0.activityState, content: $0.content.state)
        }
    }

    nonisolated static func request(_ attributes: Attributes, _ content: ActivityContent<Attributes.ContentState>) throws -> String {
        try Activity.request(attributes: attributes, content: content, pushType: nil).id
    }

    nonisolated static func update(_ id: String, _ content: ActivityContent<Attributes.ContentState>) async {
        guard let activity = Activity<Attributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(content)
    }

    nonisolated static func end(_ id: String, _ content: ActivityContent<Attributes.ContentState>?,
                                _ policy: ActivityUIDismissalPolicy) async {
        guard let activity = Activity<Attributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.end(content, dismissalPolicy: policy)
    }
}
