import Foundation
import Synchronization
@testable import Eddy

/// Fixed reference instant used across tests.
let t0 = ISO8601.date(from: "2026-09-30T10:00:00.000Z")!

func iso(_ d: Date) -> String { ISO8601.string(from: d) }

/// A throwaway UserDefaults suite.
func makeDefaults() -> UserDefaults {
    let name = "eddy.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

/// A thread-safe box for values shared with @Sendable test closures.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    var value: Value { mutex.withLock { $0 } }
    func mutate(_ body: (inout Value) -> Void) { mutex.withLock { body(&$0) } }
}
