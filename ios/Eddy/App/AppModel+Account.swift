import Foundation

/// Settings › Account › Delete account (docs/export-format.md "Account deletion"). While the request runs, no sync or
/// photo upload starts, so nothing is pushed to an account that is being deleted. The deletion is marked as pending on
/// this iPhone (`AccountDefaults.deletionPendingKey`) just before the request goes out and stays marked until its
/// outcome is known: when the answer is lost, or the app is killed between the server's answer and the wipe, the next
/// launch or refresh asks the server first (`resolvePendingAccountDeletion`) and wipes the iPhone if the account is gone.
extension AppModel: AccountDeletionHost {
    var accountDeletionPending: Bool { defaults.bool(forKey: AccountDefaults.deletionPendingKey) }

    func beginAccountDeletion() async {
        defaults.set(true, forKey: AccountDefaults.deletionPendingKey)
        isDeletingAccount = true
        // A sync or photo upload in flight stops (its rows stay queued); `refresh` starts no new one meanwhile. One that
        // still reaches the server after the deletion is refused there (no write lands for a deleted account).
        cancelNetworkWork()
    }

    func endAccountDeletion(notDeleted: Bool) {
        if notDeleted { defaults.removeObject(forKey: AccountDefaults.deletionPendingKey) }
        isDeletingAccount = false
    }

    /// Asks the server whether the account still exists after a deletion whose answer never came: gone (401) → wipe
    /// this iPhone and return to sign-in; there → the mark goes. Offline or a server error leaves the mark for the next
    /// refresh. Calls made meanwhile wait for the same check.
    func resolvePendingAccountDeletion() async {
        if let accountDeletionCheck { return await accountDeletionCheck.value }
        guard accountDeletionPending, auth.userId != nil else {
            isConfirmingAccountDeletion = false
            return
        }
        let check = Task { @MainActor in
            do {
                try await checkAccount()
                defaults.removeObject(forKey: AccountDefaults.deletionPendingKey)
            } catch APIError.unauthorized {
                await finishAccountDeletion()
            } catch {
                // Still unknown: the next refresh asks again.
            }
            isConfirmingAccountDeletion = false
            accountDeletionCheck = nil
        }
        accountDeletionCheck = check
        await check.value
    }
}
