import Foundation

/// One value worked out in a view's body, kept across redraws until its key changes: hold it in `@State` and read it
/// with `value(for:compute:)`. For work a body would otherwise repeat on every redraw (fetches per row, schedule
/// simulations) when its inputs rarely change. Main actor only, like the views that hold it.
/// The first stored property is an `Int` on purpose: build 14 (Swift 6.4, -O) miscompiled a small class whose first
/// stored property was a resilient type (`NotificationCoordinator.PendingReschedule`).
@MainActor
final class RenderMemo<Key: Equatable, Value> {
    /// Values computed (tests check a redraw computes none).
    private(set) var computes = 0
    private var entry: (key: Key, value: Value)?

    func value(for key: Key, compute: () -> Value) -> Value {
        if let entry, entry.key == key { return entry.value }
        computes += 1
        let value = compute()
        entry = (key, value)
        return value
    }
}
