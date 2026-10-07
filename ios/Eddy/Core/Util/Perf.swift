import Foundation
import os

/// Signposts for profiling: Instruments' os_signpost (or Points of Interest) track, subsystem `au.eddy.app`, category
/// `Performance`. Intervals: `launch` (AppModel init), `refresh` (with its scope), `sync.page` (applying one pulled
/// page), `reschedule` (one notification recompute), `health.import`, `bgRefresh`. Events: `liveActivity.update`,
/// `liveActivity.request`. Free when not recording: the signposter checks whether the category is enabled before it
/// formats or sends anything.
enum Perf {
    static let signposter = OSSignposter(subsystem: "au.eddy.app", category: "Performance")

    /// A synchronous interval.
    static func interval<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        try signposter.withIntervalSignpost(name, id: signposter.makeSignpostID()) { try work() }
    }

    /// An asynchronous interval on the main actor (it may suspend, so it gets its own id).
    @MainActor
    static func interval<T>(_ name: StaticString, _ work: () async throws -> T) async rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, state) }
        return try await work()
    }

    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}
