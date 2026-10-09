import Foundation
import Observation

/// What account deletion needs from the rest of the app (`AppModel` in the app, a fake in tests).
@MainActor
protocol AccountDeletionHost: AnyObject {
    /// An earlier DELETE /v1/account may have deleted the account: its answer never came (kept across launches).
    var accountDeletionPending: Bool { get }
    /// Marks a deletion as pending (kept across launches) and stops sync and photo uploads, and keeps them stopped,
    /// until `endAccountDeletion`: nothing may be pushed to an account while it is being deleted.
    func beginAccountDeletion() async
    /// The request is over and the account was not deleted (`notDeleted`), or nobody knows (then the pending mark
    /// stays, and the next refresh checks the account before it syncs). Sync runs again.
    func endAccountDeletion(notDeleted: Bool)
    /// The server deleted the account: wipe this iPhone and return to sign-in.
    func finishAccountDeletion() async
}

/// Settings › Account: export the account to a JSON file, import one, or delete the account
/// (docs/export-format.md). One action at a time.
@MainActor
@Observable
final class AccountDataModel {
    enum Activity: Equatable {
        case idle
        case exporting
        /// Part `part` of `of` is uploading.
        case importing(part: Int, of: Int)
        case deleting
    }

    private(set) var activity: Activity = .idle
    /// The downloaded export, for the share sheet.
    var exportedFile: ExportedFile?
    /// The JSON file picker for Import data is up.
    var choosingFile = false
    /// The delete sheet is up.
    var confirmingDelete = false
    /// The last import's outcome, shown in the Account card.
    private(set) var importMessage: String?
    /// Why the last action failed (nil after a success).
    var errorMessage: String?
    /// The delete sheet's own error, so it shows where the user is looking.
    private(set) var deleteError: String?

    private let api: any AccountDataAPI
    /// Pushes local edits (export and import run after it, so they see this iPhone's latest changes).
    private let syncFirst: @MainActor () async -> Void
    /// Pulls what the import wrote.
    private let syncAfterImport: @MainActor () async -> Void
    private let host: any AccountDeletionHost
    private let directory: URL

    /// POST /v1/account/import/finish calls after an import, at most (the server's cron finishes what is left).
    static let maxFinishCalls = 50

    init(api: any AccountDataAPI, syncFirst: @escaping @MainActor () async -> Void,
         syncAfterImport: @escaping @MainActor () async -> Void, host: any AccountDeletionHost,
         directory: URL = FileManager.default.temporaryDirectory) {
        self.api = api
        self.syncFirst = syncFirst
        self.syncAfterImport = syncAfterImport
        self.host = host
        self.directory = directory
    }

    var isWorking: Bool { activity != .idle }

    /// `eddy-export-YYYY-MM-DD.json`, in the user's time zone.
    static func exportFilename(now: Date, timeZone: TimeZone) -> String {
        "\(AccountDefaults.exportFilePrefix)\(DayKey.string(now, timeZone: timeZone)).json"
    }

    func export(now: Date = .now, timeZone: TimeZone = .current) async {
        guard !isWorking else { return }
        activity = .exporting
        defer { activity = .idle }
        errorMessage = nil
        await syncFirst()
        let url = directory.appending(path: Self.exportFilename(now: now, timeZone: timeZone))
        do {
            // Off the main actor, a page at a time: a heavy account is tens of MB.
            try await AccountExportWriter.write(api: api, to: url)
            exportedFile = ExportedFile(url: url)
        } catch is AccountExportWriter.WriteError {
            // A body cut off or not as the server writes it: never hand the user a file that silently misses rows.
            errorMessage = "The export was incomplete. Try again."
        } catch {
            errorMessage = "Couldn’t export your data. \(APIKeysViewModel.describe(error))"
        }
    }

    func importFile(_ data: Data) async {
        guard !isWorking else { return }
        errorMessage = nil
        importMessage = nil
        activity = .importing(part: 1, of: 1)
        defer { activity = .idle }
        let parts: [Data]
        do {
            // Off the main actor: reading and splitting a big file takes a while.
            parts = try await AccountImportParts.split(data)
        } catch let error as AccountImportParts.ReadError {
            errorMessage = error.message
            return
        } catch {
            errorMessage = "Couldn’t read that file."
            return
        }
        activity = .importing(part: 1, of: parts.count)
        await syncFirst()
        var summary = AccountImportSummary()
        for (i, part) in parts.enumerated() {
            activity = .importing(part: i + 1, of: parts.count)
            do {
                summary = summary.adding(try await api.importAccount(part: part))
            } catch {
                // Parts already sent stay imported; importing the file again skips them.
                let done = i == 0 ? "" : " \(summary.totals.applied) rows were imported; importing the file again finishes it."
                errorMessage = "Import stopped. \(APIKeysViewModel.describe(error))\(done)"
                if i > 0 {
                    await finishImport(summary)
                    await syncAfterImport()
                }
                return
            }
        }
        await finishImport(summary)
        importMessage = summary.message
        if let first = summary.errors.first {
            errorMessage = "Refused: \(first.section) \(first.reason)" + (summary.totals.rejected > 1 ? " and \(summary.totals.rejected - 1) more." : ".")
        }
        await syncAfterImport()
    }

    /// Matches imported runs to plans and hides duplicate activities (the server does it in steps). A failure is not
    /// the user's problem: the server's cron finishes it within the hour.
    private func finishImport(_ summary: AccountImportSummary) async {
        guard summary.needsFinish else { return }
        for _ in 0..<Self.maxFinishCalls {
            guard let done = try? await api.finishImport(), !done else { return }
        }
    }

    /// Deletes the account on the server, then wipes this iPhone. Returns true when the account is gone.
    ///
    /// Sync and photo uploads stop first, so nothing is pushed while the account is deleted. When the request may have
    /// reached the server but its answer never came back, nobody knows whether the account is gone: the sheet says so
    /// and offers a retry, and the app checks on its next refresh. A retry (or that check) that finds the session
    /// gone after such an attempt means the deletion went through: the iPhone is wiped.
    @discardableResult
    func deleteAccount() async -> Bool {
        guard !isWorking else { return false }
        activity = .deleting
        defer { activity = .idle }
        deleteError = nil
        let mayBeDeletedAlready = host.accountDeletionPending
        await host.beginAccountDeletion()
        do {
            try await api.deleteAccount()
        } catch {
            switch Self.deleteOutcome(error, mayBeDeletedAlready: mayBeDeletedAlready) {
            case .deleted:
                break
            case .notDeleted(let message):
                deleteError = message
                host.endAccountDeletion(notDeleted: true)
                return false
            case .unknown(let message):
                deleteError = message
                host.endAccountDeletion(notDeleted: false)
                return false
            }
        }
        await host.finishAccountDeletion()
        return true
    }

    func clearDeleteError() { deleteError = nil }

    enum DeleteOutcome: Equatable {
        case deleted
        case notDeleted(String)
        /// The request may have been carried out.
        case unknown(String)
    }

    static let unconfirmedDeletion =
        "Couldn’t confirm the deletion: Eddy didn’t answer. Your account may already be deleted. Connect to the internet and try again."

    /// What a failed DELETE means. A dropped connection or a server error can come after the server deleted the
    /// account; a 401 after such an attempt means the session went with the account.
    static func deleteOutcome(_ error: Error, mayBeDeletedAlready: Bool) -> DeleteOutcome {
        switch error as? APIError {
        case .unauthorized:
            mayBeDeletedAlready ? .deleted : .notDeleted("Sign in again, then delete the account.")
        case .server(let status, _, _) where status >= 500:
            .unknown(unconfirmedDeletion)
        case .server(_, _, let message):
            .notDeleted("Nothing was deleted. \(message)")
        case .transport, .decoding, nil:
            .unknown(unconfirmedDeletion)
        }
    }
}
