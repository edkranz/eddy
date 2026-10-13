import Foundation
import os
import Synchronization

/// One thing the app did, for a bug report's "what was the user doing": a screen shown, an action taken, a sync, an
/// error the user saw. Messages are short and name no secrets (no tokens, keys or email).
struct Breadcrumb: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case screen, action, workout, sync, error, notification, account, app
    }

    var at: Date
    var kind: Kind
    var message: String
}

/// The last `capacity` breadcrumbs, oldest first. A value: `Breadcrumbs` keeps the app's one behind a lock.
struct BreadcrumbRing: Equatable, Sendable {
    let capacity: Int
    private var storage: [Breadcrumb] = []
    /// Where the next breadcrumb goes once the ring is full (the oldest one's slot).
    private var head = 0

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    mutating func append(_ crumb: Breadcrumb) {
        if storage.count < capacity {
            storage.append(crumb)
        } else {
            storage[head] = crumb
            head = (head + 1) % capacity
        }
    }

    /// Oldest first.
    var items: [Breadcrumb] { Array(storage[head...] + storage[..<head]) }

    var count: Int { storage.count }

    mutating func removeAll() {
        storage.removeAll()
        head = 0
    }
}

/// The app's breadcrumb trail: `Breadcrumbs.add(.action, "Workout started")` from anywhere, any thread. Each one also
/// goes to the unified log (subsystem `au.eddy.app`, category `breadcrumb`), so Console shows the same trail.
enum Breadcrumbs {
    static let capacity = 60
    /// Longer messages are cut: the trail rides in a 64 KB report.
    static let maxMessageLength = 200

    private static let ring = Mutex(BreadcrumbRing(capacity: capacity))
    private static let logger = Logger(subsystem: "au.eddy.app", category: "breadcrumb")

    static func add(_ kind: Breadcrumb.Kind, _ message: String, at: Date = .now) {
        let text = clipped(message)
        ring.withLock { $0.append(Breadcrumb(at: at, kind: kind, message: text)) }
        if kind == .error {
            logger.error("[\(kind.rawValue, privacy: .public)] \(text, privacy: .public)")
        } else {
            logger.info("[\(kind.rawValue, privacy: .public)] \(text, privacy: .public)")
        }
    }

    /// The trail now, oldest first.
    static func snapshot() -> [Breadcrumb] {
        ring.withLock { $0.items }
    }

    static func clipped(_ message: String) -> String {
        let oneLine = message.replacingOccurrences(of: "\n", with: " ")
        guard oneLine.count > maxMessageLength else { return oneLine }
        return String(oneLine.prefix(maxMessageLength - 1)) + "…"
    }
}
