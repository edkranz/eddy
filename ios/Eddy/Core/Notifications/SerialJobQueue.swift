import Foundation

/// Runs async jobs one at a time, in the order they were queued: each waits for the one before it. Every change to
/// the pending notifications goes through one (`GTGNotificationService.queue`, shared by the coordinator), so a
/// reschedule that started with older data can never add its requests after a newer one, or after sign-out, cleared
/// them, and each sizes its budget against what the one before it left pending.
@MainActor
final class SerialJobQueue {
    private var tail: Task<Void, Never>?

    func run(_ work: @escaping @MainActor () async -> Void) async {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        tail = task
        await task.value
    }
}
